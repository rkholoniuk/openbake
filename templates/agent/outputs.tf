output "container" {
  description = "Container name, or null when stopped."
  value       = var.running ? docker_container.agent[0].name : null
}

output "network" {
  description = "The deployment's own network."
  value       = docker_network.agent.name
}

output "volume" {
  description = "Data volume name."
  value       = docker_volume.data.name
}

output "local_ports" {
  description = "Local UI ports as 127.0.0.1:<port>."
  value       = var.running ? { for k, p in var.local_ports : k => "127.0.0.1:${p}" } : {}
}

output "pids_limit" {
  description = "PID limit the deploy driver applies with docker update --pids-limit after every apply."
  value       = var.pids_limit
}

output "image_id" {
  description = "Image ID the container runs; checklist C01 checks its RepoDigests."
  value       = docker_image.agent.image_id
}
