# The bundled OpenBao (docs/superpowers/specs/2026-12-29-personal-agent-deployment-design.md).
# Reachable only on the stack's internal `bao` network: plain HTTP never leaves that network.
# An external HashiCorp Vault or OpenBao uses TLS instead (deploy driver settings).
#
# Integrated storage, one node (OpenBao 2 has no file backend). The volume keeps the
# historical path /openbao/file, which the image owns as UID 100.
storage "raft" {
  path    = "/openbao/file"
  node_id = "openbao"
}

listener "tcp" {
  address     = "0.0.0.0:8200"
  tls_disable = true
}

ui           = false
api_addr     = "http://openbao:8200"
cluster_addr = "http://openbao:8201"
log_level    = "warn"
