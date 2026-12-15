# UI prototype

A static, clickable mock of the proposed OpenBake UI ([design note](../docs/design/control-plane.md)).
Mock data only: nothing talks to Docker, OpenTofu or Ansible. Commands it shows that do not exist
yet are labelled "planned".

```sh
python3 -m http.server 8790 --bind 127.0.0.1   # from the repo root
# open http://127.0.0.1:8790/prototype/
```

Flows worth trying: **Runs → #148** (an agent's plan waits for approval at two gates) and
**Servers → build-hosts** (drift on one host, review and restore).

## Fonts

Self-hosted, SIL Open Font License 1.1 (licence and copyright: `fonts/OFL-Archivo.txt`,
`fonts/OFL-JetBrainsMono.txt`), downloaded from Google Fonts:

| File | Source | sha256 |
|---|---|---|
| `fonts/archivo.woff2` | `https://fonts.gstatic.com/s/archivo/v25/k3kQo8UDI-1M0wlSfdnoLmvDIaI.woff2` | `4c98b9d490d1698ec95f2ff17a6c7d0e72691864c0c5d7bc2a2c161b45afe5ad` |
| `fonts/jetbrains-mono.woff2` | `https://fonts.gstatic.com/s/jetbrainsmono/v24/tDbv2o-flEEny0FZhsfKu5WU4zr3E_BX0PnT8RD8yKwBNntkaToggR7BYRbKPxDcwgknk-4.woff2` | `2c32b9b3ee358c119e210f6f5195f9bd34894d78a785ff2e95d60e718e400af4` |
