variable "profile" {
  description = "Profile name: ansible/profiles/<profile>.yml. Its targets must include image."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9_-]*$", var.profile))
    error_message = "profile must be a profile name such as devbox (lower-case letters, digits, - and _)."
  }
}

variable "name" {
  description = "Workspace name: container ws-<name>, volume ws-<name>-home."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9_.-]{0,62}$", var.name))
    error_message = "name must start with a lower-case letter or digit and contain only a-z, 0-9, '.', '_' and '-' (at most 63 characters)."
  }
}

variable "image_ref" {
  description = "Image reference, recorded in labels and outputs."
  type        = string
}

variable "image_id" {
  description = "Image ID (sha256:...). The container uses it, so a rebuilt or newly pulled image recreates the container on the next up."
  type        = string

  validation {
    condition     = can(regex("^sha256:[0-9a-f]{64}$", var.image_id))
    error_message = "image_id must be an image ID such as sha256:<64 hex digits> (docker image inspect -f '{{.Id}}')."
  }
}

variable "running" {
  description = "false removes the container and keeps the home volume."
  type        = bool
  default     = true
}

variable "env" {
  description = "Non-secret environment variables. Secrets go in the env file, never here: these values end up in OpenTofu state."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for k in keys(var.env) : !can(regex("(?i)(pass|secret|token|key)", k))])
    error_message = "env must not contain secrets (keys matching pass, secret, token or key). Put them in the workspace env file instead: it never reaches OpenTofu state."
  }

  validation {
    condition     = alltrue([for k in keys(var.env) : can(regex("^[A-Za-z_][A-Za-z0-9_]*$", k))])
    error_message = "env keys must be valid variable names."
  }
}

variable "env_file_path" {
  description = "Absolute path of the env file on the Docker host; bind-mounted read-only at /run/ws/env."
  type        = string

  validation {
    condition     = startswith(var.env_file_path, "/")
    error_message = "env_file_path must be an absolute path on the Docker host."
  }
}

variable "bind_address" {
  description = "Host address for published ports. 0.0.0.0 exposes the workspace to the network: set it explicitly only if you mean that."
  type        = string
  default     = "127.0.0.1"
}

variable "state_id" {
  description = "UUID of this state directory, put on every resource as ws.state-id so a second state for the same name is refused."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.state_id))
    error_message = "state_id must be a lower-case UUID."
  }
}

variable "profiles_dir" {
  description = "Directory with the profile files; only targets and workspace.ports are read."
  type        = string
  default     = null
}

variable "docker_ssh_opts" {
  description = "Extra ssh options for ssh:// Docker endpoints (scripts/workspace.sh passes known_hosts and config paths)."
  type        = list(string)
  default     = []
}
