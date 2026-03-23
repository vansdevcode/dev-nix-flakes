# mkShellHook - Generate a shell hook string for devShell
#
# Arguments:
#   projectMarker  - file path relative to project root used to find PROJECT_DIR
#                    (default: "flake.nix")
#   dataDir        - data directory path relative to PROJECT_DIR
#                    (default: ".local/nix/data")
#   exports        - attrset of env vars to export; values can be:
#                      - a string: exported as-is (can reference $PROJECT_DIR, $DATA_DIR, $PWD)
#                      - an attrset { min, max }: hash-based port computed from $PWD
#   banner         - { title: string, lines: [string] } for the welcome message (optional)
#   script         - extra shell commands to run at the end (default: "")
#
# Returns: shell hook string

{ projectMarker ? "flake.nix"
, dataDir ? ".local/nix/data"
, exports ? {}
, banner ? null
, script ? ""
}:

let
  # Separate port-range exports (need _hash) from plain string exports
  hasPortRanges = builtins.any
    (name: let v = exports.${name}; in builtins.isAttrs v && v ? min && v ? max)
    (builtins.attrNames exports);

  exportLines = builtins.concatStringsSep "\n"
    (builtins.attrValues (builtins.mapAttrs
      (name: value:
        if builtins.isAttrs value && value ? min && value ? max then
          ''export ${name}=$((${toString value.min} + (_hash % ${toString (value.max - value.min)})))''
        else
          ''export ${name}="${value}"''
      )
      exports));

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

  ${if hasPortRanges then ''_hash=$(printf "%s" "$PWD" | cksum | awk '{print $1}')'' else ""}

  ${exportLines}

  ${bannerLines}

  ${script}
''
