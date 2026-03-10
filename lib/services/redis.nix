# services.redis - Redis process-compose process definition
#
# Arguments:
#   pkgs    - nixpkgs package set
#   package - Redis package (default: pkgs.redis)
#   port    - port string (default: "6379")
#
# Returns: {
#   processes - attrset of process-compose process definitions
#   packages  - list of packages to include in buildInputs
# }
#
# Expects at runtime:
#   $DATA_DIR - base data directory

{ pkgs
, package ? pkgs.redis
, port ? "6379"
}:

{
  processes = {
    redis = {
      command = pkgs.writeShellScript "redis-start" ''
        mkdir -p "$DATA_DIR/redis"
        exec ${package}/bin/redis-server \
          --port ${port} \
          --dir "$DATA_DIR/redis" \
          --daemonize no
      '';
      readiness_probe = {
        exec = {
          command = pkgs.writeShellScript "redis-health" ''
            ${package}/bin/redis-cli -p ${port} ping | grep -q PONG
          '';
        };
        initial_delay_seconds = 1;
        period_seconds = 2;
        timeout_seconds = 3;
        failure_threshold = 5;
      };
    };
  };
  packages = [ package ];
}
