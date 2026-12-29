# Plan-level tests of the agent template: `make test-template` (tofu test, mocked provider).
# Real deployments are `make test-agent` (slice D4).

mock_provider "docker" {}

variables {
  name        = "alice-hermes"
  owner       = "alice"
  agent       = "hermes"
  state_id    = "0b5c3f2e-6f5a-4c43-9d0a-3c1e2f4a5b6c"
  image       = "example.org/hermes-agent:v1@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  uid         = 10000
  data_path   = "/opt/data"
  secrets_dir = "/home/me/.local/state/openbake/agents/alice-hermes/secrets"
  env         = { HOME = "/opt/data", TELEGRAM_BOT_TOKEN_FILE = "/run/secrets/telegram_bot_token" }
}

run "hardened_by_default" {
  command = plan

  assert {
    condition     = docker_container.agent[0].name == "agent-alice-hermes" && docker_network.agent.name == "agent-alice-hermes-net" && docker_volume.data.name == "agent-alice-hermes-data"
    error_message = "resources are named agent-<name>, agent-<name>-net and agent-<name>-data"
  }
  assert {
    condition     = docker_image.agent.name == var.image && docker_image.agent.keep_locally
    error_message = "the digest-pinned image is pulled and kept"
  }
  assert {
    condition     = docker_container.agent[0].user == "10000:10000"
    error_message = "runs as the catalogue UID and GID (C02)"
  }
  assert {
    condition     = docker_container.agent[0].read_only && !docker_container.agent[0].privileged
    error_message = "read-only root filesystem, not privileged (C03, C06)"
  }
  assert {
    condition     = one(docker_container.agent[0].capabilities).drop == toset(["ALL"]) && length(coalesce(one(docker_container.agent[0].capabilities).add, [])) == 0
    error_message = "all capabilities dropped, none added (C04)"
  }
  assert {
    condition     = contains(docker_container.agent[0].security_opts, "no-new-privileges:true")
    error_message = "no-new-privileges (C05)"
  }
  assert {
    condition     = docker_container.agent[0].network_mode == "agent-alice-hermes-net" && length(docker_container.agent[0].networks_advanced) == 0
    error_message = "on its own network only (C07)"
  }
  assert {
    condition     = one(docker_container.agent[0].mounts).source == var.secrets_dir && one(docker_container.agent[0].mounts).target == "/run/secrets" && one(docker_container.agent[0].mounts).read_only
    error_message = "the secrets directory is the only bind mount, read-only at /run/secrets (C08, C09)"
  }
  assert {
    condition     = one(docker_container.agent[0].volumes).volume_name == "agent-alice-hermes-data" && one(docker_container.agent[0].volumes).container_path == "/opt/data"
    error_message = "the data volume is mounted at data_path"
  }
  assert {
    condition     = length(docker_container.agent[0].ports) == 0
    error_message = "no published ports by default (C10)"
  }
  assert {
    condition     = docker_container.agent[0].memory == 2048 && docker_container.agent[0].memory_swap == 2048 && docker_container.agent[0].cpus == "2" && output.pids_limit == 512
    error_message = "memory and CPU limits are set, and the PID limit is handed to the driver (C12)"
  }
  assert {
    condition     = docker_container.agent[0].restart == "unless-stopped"
    error_message = "the restart policy respects a manual stop (C13)"
  }
  assert {
    condition = alltrue([
      for l in [["ob.managed", "true"], ["ob.kind", "agent"], ["ob.agent", "hermes"], ["ob.owner", "alice"], ["ob.name", "alice-hermes"], ["ob.state-id", var.state_id]] :
      contains([for x in docker_container.agent[0].labels : [x.label, x.value]], l) &&
      contains([for x in docker_volume.data.labels : [x.label, x.value]], l) &&
      contains([for x in docker_network.agent.labels : [x.label, x.value]], l)
    ])
    error_message = "every resource carries the ob.* labels (C14)"
  }
  assert {
    condition     = docker_container.agent[0].tmpfs["/tmp"] == "rw,noexec,nosuid,nodev,size=256m"
    error_message = "/tmp is a noexec tmpfs"
  }
}

run "local_ui_binds_loopback_only" {
  command = plan
  variables {
    local_ports = { "9119" = 19119 }
  }

  assert {
    condition     = length(docker_container.agent[0].ports) == 1 && docker_container.agent[0].ports[0].ip == "127.0.0.1" && docker_container.agent[0].ports[0].internal == 9119 && docker_container.agent[0].ports[0].external == 19119
    error_message = "a declared local UI port binds to 127.0.0.1 only"
  }
}

run "stopped_keeps_network_and_volume" {
  command = plan
  variables {
    running = false
  }

  assert {
    condition     = length(docker_container.agent) == 0 && docker_volume.data.name == "agent-alice-hermes-data" && docker_network.agent.name == "agent-alice-hermes-net"
    error_message = "running = false removes only the container"
  }
}

run "refuses_unpinned_image" {
  command = plan
  variables {
    image = "example.org/hermes-agent:latest"
  }
  expect_failures = [var.image]
}

run "refuses_root" {
  command = plan
  variables {
    uid = 0
  }
  expect_failures = [var.uid]
}

run "refuses_secret_in_env" {
  command = plan
  variables {
    env = { TELEGRAM_BOT_TOKEN = "123456789:not-a-real-token" }
  }
  expect_failures = [var.env]
}

run "refuses_secret_file_outside_run_secrets" {
  command = plan
  variables {
    env = { OPENAI_API_KEY_FILE = "/opt/data/key" }
  }
  expect_failures = [var.env]
}

run "refuses_unknown_kind" {
  command = plan
  variables {
    agent = "other"
  }
  expect_failures = [var.agent]
}

run "refuses_relative_secrets_dir" {
  command = plan
  variables {
    secrets_dir = "secrets"
  }
  expect_failures = [var.secrets_dir]
}

run "refuses_a_socket_directory_as_secrets_dir" {
  command = plan
  variables {
    secrets_dir = "/var/run"
  }
  expect_failures = [var.secrets_dir]
}

run "refuses_another_deployments_secrets_dir" {
  command = plan
  variables {
    secrets_dir = "/home/me/.local/state/openbake/agents/bob-hermes/secrets"
  }
  expect_failures = [var.secrets_dir]
}

run "refuses_dot_dot_in_secrets_dir" {
  command = plan
  variables {
    secrets_dir = "/var/run/../x/agents/alice-hermes/secrets"
  }
  expect_failures = [var.secrets_dir]
}

run "refuses_auth_in_env" {
  command = plan
  variables {
    env = { GATEWAY_AUTH = "x" }
  }
  expect_failures = [var.env]
}
