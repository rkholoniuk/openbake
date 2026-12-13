# Provider versions are exact; .terraform.lock.hcl (committed) pins their hashes
# for linux_amd64 and linux_arm64, the platforms of the tofu tool image.
# Regenerate after a version change with `make tofu-lock`.
terraform {
  required_version = "~> 1.13.0"

  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "= 4.7.0"
    }
  }

  # Local state in .state/<host-id>/<name>/terraform.tfstate (the Makefile passes
  # -backend-config=path=...).
  backend "local" {}
}
