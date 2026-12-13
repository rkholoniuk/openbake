# One workspace on one Docker endpoint: a container that can come and go
# (running = false removes it) and a home volume that stays until destroy.
# The endpoint comes from DOCKER_HOST (the Makefile resolves it).
provider "docker" {
  # Only used for ssh:// endpoints.
  ssh_opts = var.docker_ssh_opts
}

locals {
  profiles_dir = coalesce(var.profiles_dir, "${path.module}/../../ansible/profiles")
  profile_file = "${local.profiles_dir}/${var.profile}.yml"
  profile      = yamldecode(file(local.profile_file))
  targets      = try(local.profile.targets, [])
  ports_raw    = try(local.profile.workspace.ports, null)
  ports        = local.ports_raw == null ? tomap({}) : tomap({ for k, v in local.ports_raw : k => tonumber(v) })

  labels = {
    "ws.managed"  = "true"
    "ws.name"     = var.name
    "ws.profile"  = var.profile
    "ws.state-id" = var.state_id
  }
}

resource "terraform_data" "profile_check" {
  input = var.profile

  lifecycle {
    precondition {
      condition     = contains(local.targets, "image")
      error_message = "Profile ${var.profile} has no image target (targets: ${jsonencode(local.targets)}); it can't run as a workspace. Use make host for machine profiles."
    }
  }
}

resource "docker_volume" "home" {
  name = "ws-${var.name}-home"

  dynamic "labels" {
    for_each = local.labels
    content {
      label = labels.key
      value = labels.value
    }
  }

  # The volume holds the user's files: never replace it because an argument changed.
  lifecycle {
    ignore_changes = all
  }

  depends_on = [terraform_data.profile_check]
}

resource "docker_container" "ws" {
  count = var.running ? 1 : 0

  name     = "ws-${var.name}"
  hostname = var.name
  image    = var.image_id
  # No command: the image CMD runs under its tini + ws-init entrypoint.
  tty        = true
  stdin_open = true
  restart    = "unless-stopped"
  must_run   = true

  env = [for k in sort(keys(var.env)) : "${k}=${var.env[k]}"]

  volumes {
    volume_name    = docker_volume.home.name
    container_path = "/home/user"
  }

  mounts {
    type      = "bind"
    source    = var.env_file_path
    target    = "/run/ws/env"
    read_only = true
  }

  dynamic "ports" {
    for_each = local.ports
    content {
      internal = ports.value
      external = ports.value
      ip       = var.bind_address
    }
  }

  dynamic "labels" {
    for_each = merge(local.labels, { "ws.image" = var.image_ref })
    content {
      label = labels.key
      value = labels.value
    }
  }

  depends_on = [terraform_data.profile_check]
}
