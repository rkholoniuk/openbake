# One personal agent on one Docker endpoint: its own network, a data volume that stays until
# destroy, and a hardened container that can come and go (running = false removes it).
# The endpoint comes from DOCKER_HOST. Design:
# docs/superpowers/specs/2026-12-29-personal-agent-deployment-design.md.
provider "docker" {
  ssh_opts = var.docker_ssh_opts
}

locals {
  labels = {
    "ob.managed"  = "true"
    "ob.kind"     = "agent"
    "ob.agent"    = var.agent
    "ob.name"     = var.name
    "ob.owner"    = var.owner
    "ob.state-id" = var.state_id
  }
  user = "${var.uid}:${var.uid}"
}

# Its own bridge network: no other deployment's containers join it (checklist C07). Not internal,
# because the agent needs outbound HTTPS to Telegram and its LLM provider.
resource "docker_network" "agent" {
  name   = "agent-${var.name}-net"
  driver = "bridge"

  dynamic "labels" {
    for_each = local.labels
    content {
      label = labels.key
      value = labels.value
    }
  }
}

resource "docker_volume" "data" {
  name = "agent-${var.name}-data"

  dynamic "labels" {
    for_each = local.labels
    content {
      label = labels.key
      value = labels.value
    }
  }

  # The volume holds the agent's memory and sessions: never replace it because an argument changed.
  lifecycle {
    ignore_changes = all
  }
}

# Pulled by digest and kept: the container runs the image ID, so OpenTofu compares IDs, and a
# catalogue bump (new digest) replaces the container.
resource "docker_image" "agent" {
  name         = var.image
  keep_locally = true
}

resource "docker_container" "agent" {
  count = var.running ? 1 : 0

  name       = "agent-${var.name}"
  hostname   = "agent-${var.name}"
  image      = docker_image.agent.image_id
  entrypoint = length(var.entrypoint) > 0 ? var.entrypoint : null
  command    = length(var.command) > 0 ? var.command : null
  user       = local.user
  init       = var.init
  restart    = "unless-stopped"
  must_run   = true

  env = [for k in sort(keys(var.env)) : "${k}=${var.env[k]}"]

  # Hardening (checklist C02 to C06, C12). The PID limit is not here: the provider has no
  # pids_limit, so the deploy driver runs `docker update --pids-limit` after every apply, then
  # the checklist (C12 fails without it).
  read_only     = true
  privileged    = false
  security_opts = ["no-new-privileges:true"]
  capabilities {
    drop = ["ALL"]
  }
  tmpfs  = var.tmpfs
  memory = var.memory_mb
  # Equal to memory: no swap (secrets in memory are never paged out), and no drift (Docker
  # otherwise reports twice the memory).
  memory_swap = var.memory_mb
  cpus        = var.cpus
  ipc_mode    = "private"
  log_driver  = "json-file"
  log_opts    = { "max-size" = "10m", "max-file" = "3" }

  # Only its own network: network_mode names it, so the default bridge is never joined.
  network_mode = docker_network.agent.name

  volumes {
    volume_name    = docker_volume.data.name
    container_path = var.data_path
  }

  mounts {
    type      = "bind"
    source    = var.secrets_dir
    target    = "/run/secrets"
    read_only = true
  }

  dynamic "ports" {
    for_each = var.local_ports
    content {
      internal = tonumber(ports.key)
      external = ports.value
      ip       = "127.0.0.1"
    }
  }

  dynamic "labels" {
    for_each = local.labels
    content {
      label = labels.key
      value = labels.value
    }
  }
}
