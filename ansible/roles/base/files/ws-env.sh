# shellcheck shell=sh
# Shared by ws-init, /etc/profile.d/ws-env.sh, ws-repo and git-credential-ws.
#
# ws_env_load FILE
#   Exports the KEY=VALUE lines of a workspace env file (make up mounts it at
#   /run/ws/env). Only lines whose key matches ^[A-Z_][A-Z0-9_]*$ count; other
#   lines (comments, blanks) are ignored. Values are taken literally: never
#   evaluated by a shell, no quotes removed. Keys that would break the shell or
#   the loader (HOME, PATH, LD_*, ...) are skipped.
ws_env_load() {
  [ -r "$1" ] || return 0
  while IFS= read -r ws_env_line || [ -n "$ws_env_line" ]; do
    case $ws_env_line in
      *=*) ;;
      *) continue ;;
    esac
    ws_env_key=${ws_env_line%%=*}
    case $ws_env_key in
      '' | [!A-Z_]* | *[!A-Z0-9_]*) continue ;;
      HOME | USER | LOGNAME | SHELL | PATH | PWD | OLDPWD | IFS | ENV | BASH_ENV | PS4 | LD_*) continue ;;
    esac
    export "$ws_env_key=${ws_env_line#*=}"
  done < "$1"
  unset ws_env_line ws_env_key
}

# ws_workspace_dir
#   Prints the directory shells and editors open: ~/workspace/<dir> when
#   `make up REPO=...` recorded a checkout in ~/.local/state/ws/workdir and it
#   still exists, otherwise ~/workspace.
ws_workspace_dir() {
  ws_wd_home=${HOME:-/home/user}
  ws_wd_dir=$ws_wd_home/workspace
  if [ -r "$ws_wd_home/.local/state/ws/workdir" ]; then
    IFS= read -r ws_wd_rel < "$ws_wd_home/.local/state/ws/workdir" || true
    case ${ws_wd_rel:-} in
      '' | .* | */* | *..*) ;;
      *) [ -d "$ws_wd_dir/$ws_wd_rel" ] && ws_wd_dir=$ws_wd_dir/$ws_wd_rel ;;
    esac
  fi
  printf '%s\n' "$ws_wd_dir"
  unset ws_wd_home ws_wd_dir ws_wd_rel
}
