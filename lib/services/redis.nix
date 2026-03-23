# services.redis - Redis devtree process definition
#
# Arguments:
#   pkgs      - nixpkgs package set
#   package   - Redis package (default: pkgs.redis)
#   port      - port string (default: "6379"); set to "auto" for hash-based
#               per-worktree port allocation within portRange
#   portRange - { min, max } range for auto port (default: 63000–63999)
#   socket    - unix socket path (default: null); when set, port is ignored
#   domain    - list of domain strings for devtree (default: [])
#               e.g. ["redis.juiced.test"]
#
# Returns: {
#   processes   - list of devtree process definitions
#   packages    - list of packages to include in buildInputs
#   env         - attrset of environment variables for mkShellHook exports
# }
#
# Expects at runtime:
#   $DATA_DIR - base data directory

{ pkgs
, package ? pkgs.redis
, port ? "6379"
, portRange ? { min = 63000; max = 63999; }
, socket ? null
, domain ? []
}:

let
  useSocket = socket != null;
  autoPort = port == "auto" && !useSocket;
  effectivePort = if autoPort then "$REDIS_PORT" else port;
  serverArgs = if useSocket then
    "--port 0 --unixsocket ${socket} --unixsocketperm 770"
  else
    "--port ${effectivePort}";
in
{
  processes = [
    ({
      name = "redis";
      cmd = pkgs.writeShellScript "redis-start" ''
        mkdir -p "$DATA_DIR/redis"
        exec ${package}/bin/redis-server \
          ${serverArgs} \
          --dir "$DATA_DIR/redis" \
          --save "" \
          --daemonize no
      '';
      restart = "on_failure";
    } // (if useSocket then { inherit socket; }
         else if autoPort then { envFromShell = [ "REDIS_PORT" ]; }
         else { inherit port; })
      // (if domain != [] then { inherit domain; } else {}))

  ];
  packages = [ package ];
  env = { REDIS_DATADIR = "$DATA_DIR/redis"; }
    // (if useSocket then { REDIS_SOCKET = socket; }
        else { REDIS_PORT = if autoPort then portRange else port; });
}
