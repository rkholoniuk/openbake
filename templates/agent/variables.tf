variable "name" {
  description = "Deployment name: network agent-<name>-net, volume agent-<name>-data, container agent-<name>."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9_.-]{0,62}$", var.name))
    error_message = "name must start with a lower-case letter or digit and contain only a-z, 0-9, '.', '_' and '-' (at most 63 characters)."
  }
}

variable "owner" {
  description = "The one person this agent belongs to (OpenBake user name). Recorded as ob.owner."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9_.-]{0,62}$", var.owner))
    error_message = "owner must be an OpenBake user name (a-z, 0-9, '.', '_' and '-')."
  }
}

variable "agent" {
  description = "Agent kind from the catalogue (templates/agent/kinds/<agent>.json)."
  type        = string

  validation {
    condition     = contains(["hermes", "openclaw"], var.agent)
    error_message = "agent must be hermes or openclaw."
  }
}

variable "state_id" {
  description = "UUID of this deployment's state directory, put on every resource as ob.state-id."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.state_id))
    error_message = "state_id must be a lower-case UUID."
  }
}

variable "image" {
  description = "Image reference pinned by digest (<repo>:<tag>@sha256:<64 hex>), from the catalogue."
  type        = string

  validation {
    condition     = can(regex("@sha256:[0-9a-f]{64}$", var.image))
    error_message = "image must be pinned by digest: <repo>:<tag>@sha256:<64 hex digits>."
  }
}

variable "uid" {
  description = "Numeric UID (and GID) the agent runs as. Never 0."
  type        = number

  validation {
    condition     = var.uid > 0 && floor(var.uid) == var.uid
    error_message = "uid must be a positive whole number: agents never run as root."
  }
}

variable "entrypoint" {
  description = "Entrypoint override; empty uses the image's. Hermes bypasses its s6 init (which needs root) and runs the gateway directly."
  type        = list(string)
  default     = []
}

variable "init" {
  description = "Run Docker's init as PID 1 (reaps zombies). Off for images that bring their own init."
  type        = bool
  default     = true
}

variable "command" {
  description = "Command that runs the gateway in the foreground; empty uses the image's."
  type        = list(string)
  default     = []
}

variable "data_path" {
  description = "Path inside the container where the data volume (config, memory, sessions) is mounted."
  type        = string

  validation {
    condition     = startswith(var.data_path, "/") && var.data_path != "/" && !startswith(var.data_path, "/run/secrets")
    error_message = "data_path must be an absolute path other than / and outside /run/secrets."
  }
}

variable "secrets_dir" {
  description = "Absolute host path of the rendered secrets directory, bind-mounted read-only at /run/secrets. Only the path reaches OpenTofu state, never the values."
  type        = string

  validation {
    condition     = startswith(var.secrets_dir, "/") && endswith(var.secrets_dir, "/agents/${var.name}/secrets") && !can(regex("(^|/)\\.\\.?(/|$)", var.secrets_dir))
    error_message = "secrets_dir must be the deployment's own directory: an absolute path ending in /agents/<name>/secrets, without . or .. segments."
  }
}

variable "env" {
  description = "Non-secret environment. Secrets are files in secrets_dir; a key that names one must end in _FILE and point into /run/secrets."
  type        = map(string)
  default     = {}

  validation {
    condition = alltrue([
      for k, v in var.env :
      !can(regex("(?i)(pass|secret|token|key|credential|auth)", k)) || (endswith(k, "_FILE") && startswith(v, "/run/secrets/"))
    ])
    error_message = "env must not contain secrets: a key matching pass, secret, token, key, credential or auth must end in _FILE and point into /run/secrets/."
  }

  validation {
    condition     = alltrue([for k in keys(var.env) : can(regex("^[A-Za-z_][A-Za-z0-9_]*$", k))])
    error_message = "env keys must be valid variable names."
  }
}

variable "tmpfs" {
  description = "Writable scratch paths besides the data volume (the root filesystem is read-only), as path => mount options."
  type        = map(string)
  default     = { "/tmp" = "rw,noexec,nosuid,nodev,size=256m" }
}

variable "local_ports" {
  description = "Ports of a local UI the kind declares, as container port => host port. Always bound to 127.0.0.1."
  type        = map(number)
  default     = {}
}

variable "memory_mb" {
  description = "Memory limit in MiB."
  type        = number
  default     = 2048

  validation {
    condition     = var.memory_mb >= 256
    error_message = "memory_mb must be at least 256."
  }
}

variable "cpus" {
  description = "CPU limit, as a decimal string such as \"1.5\"."
  type        = string
  default     = "2"

  validation {
    condition     = can(regex("^[0-9]+(\\.[0-9]+)?$", var.cpus)) && tonumber(var.cpus) > 0
    error_message = "cpus must be a positive decimal such as 1 or 1.5."
  }
}

variable "pids_limit" {
  description = "PID cgroup limit. The provider has no pids_limit: the deploy driver applies it with docker update after every apply (an nproc ulimit would count every process of the UID on the host)."
  type        = number
  default     = 512
}

variable "running" {
  description = "false removes the container and keeps the network and the data volume."
  type        = bool
  default     = true
}

variable "docker_ssh_opts" {
  description = "Extra ssh options for ssh:// Docker endpoints."
  type        = list(string)
  default     = []
}
