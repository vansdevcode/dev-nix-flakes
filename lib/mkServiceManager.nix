# mkServiceManager - Generate start/stop/logs scripts for a devtree service group
#
# Arguments:
#   pkgs        - nixpkgs package set
#   name        - group name, used for config file and project naming
#   start_alias - (optional) override start script name; defaults to start-<name>
#   stop_alias  - (optional) override stop script name; defaults to stop-<name>
#   logs_alias  - (optional) override logs script name; defaults to logs-<name>
#   processes   - list of devtree process definitions (concatenate from services)
#
# Returns: {
#   scripts      - list of derivations [startScript, stopScript, logsScript]
#   devtreeConfig - the generated config file (as a derivation)
# }
#
# Expects at runtime:
#   $DATA_DIR - base data directory

{ pkgs
, name
, start_alias ? "start-${name}"
, stop_alias ? "stop-${name}"
, logs_alias ? "logs-${name}"
, processes
}:

let
  # Collect all unique envFromShell var names across processes
  allEnvFromShell = builtins.foldl'
    (acc: p: acc ++ (p.envFromShell or []))
    []
    processes;
  uniqueEnvFromShell = pkgs.lib.unique allEnvFromShell;

  # Generate jq --arg flags: --arg var_MYSQL_PORT "$MYSQL_PORT" ...
  jqArgs = builtins.concatStringsSep " "
    (map (v: ''--arg "var_${v}" "''${${v}:-}"'') uniqueEnvFromShell);

  # Generate jq expression to merge forwarded vars into .env
  jqEnvMerge =
    if uniqueEnvFromShell == [] then ""
    else " + {"
      + builtins.concatStringsSep ", "
          (map (v: ''"${v}": $var_${v}'') uniqueEnvFromShell)
      + "}";

  configTemplate = pkgs.writeText "${name}-devtree.json" (builtins.toJSON {
    project = { name = name; };
    process = processes;
  });

  # At runtime, inject DATA_DIR (and any envFromShell vars) into each process
  # env and expand $DATA_DIR in socket paths so devtree (a daemon with its own
  # environment) gives each project the correct values.
  runtimeConfig = "$DATA_DIR/.devtree-${name}.json";

  mkRuntimeConfig = ''
    ${pkgs.jq}/bin/jq --arg datadir "$DATA_DIR" ${jqArgs} '
      .process |= map(
        .env = (.env // {}) + {DATA_DIR: $datadir}${jqEnvMerge}
        | if .socket then .socket |= gsub("\\$DATA_DIR"; $datadir) else . end
        | del(.envFromShell)
      )
    ' ${configTemplate} > "${runtimeConfig}"
  '';

  startScript = pkgs.writeShellScriptBin start_alias ''
    ${mkRuntimeConfig}
    exec devtree process up -f "${runtimeConfig}"
  '';

  stopScript = pkgs.writeShellScriptBin stop_alias ''
    devtree process down -f "${runtimeConfig}"
  '';

  logsScript = pkgs.writeShellScriptBin logs_alias ''
    exec devtree process logs -f "${runtimeConfig}" "$@"
  '';

in {
  scripts = [ startScript stopScript logsScript ];
  inherit startScript stopScript logsScript;
  devtreeConfig = configTemplate;
}
