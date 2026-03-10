# mkShellHook - Generate a shell hook string for devShell
#
# Arguments:
#   projectMarker  - file path relative to project root used to find PROJECT_DIR
#                    (default: "flake.nix")
#   dataDir        - data directory path relative to PROJECT_DIR
#                    (default: ".local/nix/data")
#   exports        - attrset of env vars to export (values can reference $PROJECT_DIR, $DATA_DIR, $PWD)
#   perWorktree    - attrset of env vars derived per-worktree using hash-based port allocation
#                    each value is an attrset: { min, max } for port range, or a string for direct value
#   banner         - { title: string, lines: [string] } for the welcome message (optional)
#
# Returns: shell hook string

{ projectMarker ? "flake.nix"
, dataDir ? ".local/nix/data"
, exports ? {}
, perWorktree ? {}
, banner ? null
}:

let
  exportLines = builtins.concatStringsSep "\n"
    (builtins.attrValues (builtins.mapAttrs
      (name: value: ''export ${name}="${value}"'')
      exports));

  worktreeLines = builtins.concatStringsSep "\n"
    (builtins.attrValues (builtins.mapAttrs
      (name: value:
        if builtins.isAttrs value && value ? min && value ? max then
          ''export ${name}=$((${toString value.min} + (_hash % ${toString (value.max - value.min)})))''
        else
          ''export ${name}="${toString value}"''
      )
      perWorktree));

  bannerLines =
    if banner == null then ""
    else ''
      echo "${banner.title}"
    '' + builtins.concatStringsSep "\n"
      (map (line: ''echo "  ${line}"'') (banner.lines or []))
    + ''\necho ""'';

in ''
  # Derive PROJECT_DIR by finding ${projectMarker} above PWD
  _dir="$PWD"
  while [ "$_dir" != "/" ]; do
    if [ -f "$_dir/${projectMarker}" ]; then
      export PROJECT_DIR="$_dir"
      break
    fi
    _dir="$(dirname "$_dir")"
  done

  export DATA_DIR="$PROJECT_DIR/${dataDir}"
  mkdir -p "$DATA_DIR"

  ${exportLines}

  # Per-worktree values (PWD is the worktree dir when entered via direnv)
  _hash=$(printf "%s" "$PWD" | cksum | awk '{print $1}')
  ${worktreeLines}

  ${bannerLines}
''
