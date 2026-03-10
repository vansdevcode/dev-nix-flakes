# mkServiceManager - Generate start/stop scripts for a process-compose service group
#
# Arguments:
#   pkgs       - nixpkgs package set
#   name       - group name, produces start-<name> / stop-<name> commands
#   processes  - attrset of process-compose process definitions (merge from services)
#   pcVersion  - process-compose config version (default: "0.5")
#   strict     - is_strict flag (default: true)
#
# Returns: {
#   scripts              - list of derivations [startScript, stopScript]
#   processComposeConfig - the generated YAML config (as a derivation)
# }
#
# Expects at runtime:
#   $DATA_DIR - base data directory

{ pkgs
, name
, processes
, pcVersion ? "0.5"
, strict ? true
}:

let
  pc = "${pkgs.process-compose}/bin/process-compose";

  configFile = pkgs.writeText "${name}-process-compose.yaml" (builtins.toJSON {
    version = pcVersion;
    is_strict = strict;
    inherit processes;
  });

  socket = "$DATA_DIR/pc-${name}.sock";

  startScript = pkgs.writeShellScriptBin "start-${name}" ''
    if [ "''${1:-}" = "--foreground" ]; then
      shift
      exec ${pc} up \
        -f ${configFile} \
        --unix-socket "${socket}" \
        --log-file "$DATA_DIR/${name}.log" \
        "$@"
    else
      echo "Starting ${name} services in background..."
      ${pc} up \
        -f ${configFile} \
        --unix-socket "${socket}" \
        --log-file "$DATA_DIR/${name}.log" \
        --detached \
        "$@"
      echo "${name} services started. Log: $DATA_DIR/${name}.log"
    fi
  '';

  stopScript = pkgs.writeShellScriptBin "stop-${name}" ''
    if [ ! -S "${socket}" ]; then
      echo "${name} services are not running."
      exit 0
    fi
    echo "Stopping ${name} services..."
    ${pc} down --unix-socket "${socket}"
    echo "${name} services stopped."
  '';

in {
  scripts = [ startScript stopScript ];
  processComposeConfig = configFile;
}
