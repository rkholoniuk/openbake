# Plan-level tests of the Docker template: `make test-template` (tofu test).
# The Docker provider is mocked, so no daemon is needed. The lifecycle against a
# real daemon (up, stop, image change, down, REPO=) is tests/workspace.sh.

mock_provider "docker" {}

variables {
  profile       = "devbox"
  name          = "t1"
  image_ref     = "ws-devbox:local"
  image_id      = "sha256:0000000000000000000000000000000000000000000000000000000000000001"
  env_file_path = "/home/me/.config/ws/local-abc/t1.env"
  state_id      = "0b5c3f2e-6f5a-4c43-9d0a-3c1e2f4a5b6c"
}

run "devbox_runs_on_loopback" {
  command = plan

  assert {
    condition     = docker_container.ws[0].name == "ws-t1"
    error_message = "container must be named ws-<name>"
  }
  assert {
    condition     = docker_volume.home.name == "ws-t1-home"
    error_message = "volume must be named ws-<name>-home"
  }
  assert {
    condition     = docker_container.ws[0].image == var.image_id
    error_message = "the container must run the image ID, so a new image recreates it"
  }
  assert {
    condition     = length(docker_container.ws[0].ports) == 1 && one(docker_container.ws[0].ports).internal == 13337 && one(docker_container.ws[0].ports).ip == "127.0.0.1"
    error_message = "devbox publishes code-server 13337 on 127.0.0.1 only"
  }
  assert {
    condition     = one(docker_container.ws[0].mounts).source == var.env_file_path && one(docker_container.ws[0].mounts).target == "/run/ws/env" && one(docker_container.ws[0].mounts).read_only
    error_message = "the env file is bind-mounted read-only at /run/ws/env"
  }
  assert {
    condition     = one(docker_container.ws[0].volumes).container_path == "/home/user"
    error_message = "home volume is mounted at /home/user"
  }
  assert {
    condition = alltrue([
      for l in [["ws.managed", "true"], ["ws.name", "t1"], ["ws.profile", "devbox"], ["ws.state-id", var.state_id]] :
      contains([for x in docker_container.ws[0].labels : [x.label, x.value]], l) &&
      contains([for x in docker_volume.home.labels : [x.label, x.value]], l)
    ])
    error_message = "container and volume carry ws.managed, ws.name, ws.profile and ws.state-id"
  }
  assert {
    condition     = docker_container.ws[0].tty && docker_container.ws[0].stdin_open
    error_message = "tty and stdin_open keep bash -l images running"
  }
}

run "stopped_keeps_volume" {
  command = plan
  variables {
    running = false
  }

  assert {
    condition     = length(docker_container.ws) == 0
    error_message = "running = false must not plan a container"
  }
  assert {
    condition     = docker_volume.home.name == "ws-t1-home"
    error_message = "the volume stays when the workspace is stopped"
  }
}

run "agent_publishes_nothing" {
  command = plan
  variables {
    profile = "agent"
  }

  assert {
    condition     = length(docker_container.ws[0].ports) == 0
    error_message = "agent has no workspace ports"
  }
}

run "data_ports_and_explicit_bind_address" {
  command = plan
  variables {
    profile      = "data"
    bind_address = "0.0.0.0"
  }

  assert {
    condition     = toset([for p in docker_container.ws[0].ports : "${p.ip}:${p.internal}"]) == toset(["0.0.0.0:3000", "0.0.0.0:8501"])
    error_message = "data publishes 3000 and 8501 on the bind address that was set"
  }
}

run "non_secret_env_is_passed" {
  command = plan
  variables {
    env = { EDITOR = "nvim", TZ = "UTC" }
  }

  assert {
    condition     = docker_container.ws[0].env == toset(["EDITOR=nvim", "TZ=UTC"])
    error_message = "env entries become container variables"
  }
}

run "secret_env_is_refused" {
  command = plan
  variables {
    env = { ANTHROPIC_API_KEY = "x" }
  }
  expect_failures = [var.env]
}

run "host_only_profile_is_refused" {
  command = plan
  variables {
    profile      = "hostonly"
    profiles_dir = "tests/profiles"
  }
  expect_failures = [terraform_data.profile_check]
}

run "bad_name_is_refused" {
  command = plan
  variables {
    name = "Bad Name"
  }
  expect_failures = [var.name]
}
