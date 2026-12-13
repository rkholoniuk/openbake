output "container" {
  description = "Container name, or null when stopped."
  value       = var.running ? docker_container.ws[0].name : null
}

output "volume" {
  description = "Home volume name."
  value       = docker_volume.home.name
}

output "ports" {
  description = "Published ports by service name, as <bind_address>:<port>."
  value       = var.running ? { for k, p in local.ports : k => "${var.bind_address}:${p}" } : {}
}

output "image" {
  description = "Image reference the workspace runs."
  value       = var.image_ref
}
