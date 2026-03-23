# services.mysql - MySQL devtree process definitions
#
# Arguments:
#   pkgs             - nixpkgs package set
#   package          - MySQL package (default: pkgs.mysql80)
#   port             - port string (default: "3306"); set to "auto" for hash-based
#                      per-worktree port allocation within portRange
#   portRange        - { min, max } range for auto port (default: 33000–33999)
#   socket           - socket path (default: /tmp/mysql-<hash>.sock derived from $PWD)
#   skipNetworking   - bind to socket only (default: false)
#   databases        - list of databases to create and seed (optional)
#                      each entry: { name; initFile? (string path); charset?; collation?; }
#   domain           - list of domain strings for devtree (default: [])
#                      e.g. ["jui-637.juiced.test"]
#
# Returns: {
#   processes  - list of devtree process definitions
#   packages   - list of packages to include in buildInputs
#   env        - attrset of environment variables for mkShellHook exports
#   scripts    - list of utility script derivations for buildInputs
#                includes: mysql-init (initializes data dir and creates/seeds
#                databases without keeping MySQL running afterward)
# }
#
# Expects at runtime:
#   $DATA_DIR - base data directory

{ pkgs
, package ? pkgs.mysql80
, port ? "3306"
, portRange ? { min = 33000; max = 33999; }
, socket ? null
, skipNetworking ? false
, databases ? []
, domain ? []
}:

let
  mysqlBin = "${package}/bin";

  hasDatabases = databases != [];
  autoPort = port == "auto";
  effectivePort = if autoPort then "$MYSQL_PORT" else port;
  hasSocket = socket != null;
  effectiveSocket = if hasSocket then socket else "/tmp/mysql-$(printf '%s' \"$PWD\" | cksum | awk '{print $1}').sock";

  mysqlProcess = {
    name = "mysql";
    cmd = pkgs.writeShellScript "mysql-start" ''
      set -euo pipefail
      MYSQL_DIR="$DATA_DIR/mysql"
      MYSQL_SOCK="${effectiveSocket}"
      mkdir -p "$MYSQL_DIR"

      if [ ! -d "$MYSQL_DIR/mysql" ]; then
        echo "Initializing MySQL data directory..."
        ${mysqlBin}/mysqld --initialize-insecure \
          --datadir="$MYSQL_DIR" \
          --log-error="$MYSQL_DIR/error.log"
        ${if hasDatabases then ''touch "$MYSQL_DIR/.needs-seed"'' else ""}
      fi

      exec ${mysqlBin}/mysqld \
        --datadir="$MYSQL_DIR" \
        --socket="$MYSQL_SOCK" \
        --pid-file="$MYSQL_DIR/mysql.pid" \
        --log-error="$MYSQL_DIR/error.log" \
        --port=${effectivePort} \
        ${if skipNetworking then "--skip-networking=1" else ""} \
        --bind-address=127.0.0.1
    '';
    restart = "on_failure";
  } // (if hasSocket then { inherit socket; }
       else if autoPort then { envFromShell = [ "MYSQL_PORT" ]; }
       else { inherit port; })
    // (if domain != [] then { inherit domain; } else {});

  # Generate the shell commands for creating and seeding all databases
  dbCommands = builtins.concatStringsSep "\n" (map (db:
    let
      charset = db.charset or "utf8mb4";
      collation = db.collation or "utf8mb4_unicode_ci";
      hasInit = db ? initFile;
    in ''
      echo "Creating database '${db.name}'..."
      ${mysqlBin}/mysql --socket="${effectiveSocket}" -u root \
        -e "CREATE DATABASE IF NOT EXISTS \`${db.name}\` CHARACTER SET ${charset} COLLATE ${collation};"
    '' + (if hasInit then ''
      echo "Importing ${db.initFile} into '${db.name}'..."
      ${mysqlBin}/mysql --socket="${effectiveSocket}" -u root ${db.name} < "${db.initFile}"
      echo "Import into '${db.name}' complete."
    '' else "")
  ) databases);

  initScript = pkgs.writeShellScriptBin "mysql-init" ''
    set -euo pipefail
    MYSQL_DIR="$DATA_DIR/mysql"
    MYSQL_SOCK="${effectiveSocket}"
    mkdir -p "$MYSQL_DIR"

    NEEDS_INIT=0
    if [ ! -d "$MYSQL_DIR/mysql" ]; then
      NEEDS_INIT=1
      echo "Initializing MySQL data directory..."
      ${mysqlBin}/mysqld --initialize-insecure \
        --datadir="$MYSQL_DIR" \
        --log-error="$MYSQL_DIR/error.log"
    else
      echo "MySQL data directory already exists at $MYSQL_DIR"
    fi

    ${if hasDatabases then ''
    echo "Starting temporary MySQL server..."
    ${mysqlBin}/mysqld \
      --datadir="$MYSQL_DIR" \
      --socket="$MYSQL_SOCK" \
      --pid-file="$MYSQL_DIR/mysql.pid" \
      --log-error="$MYSQL_DIR/error.log" \
      --port=${effectivePort} \
      --skip-networking=1 \
      --bind-address=127.0.0.1 &
    MYSQL_PID=$!

    cleanup() { kill "$MYSQL_PID" 2>/dev/null; wait "$MYSQL_PID" 2>/dev/null; }
    trap cleanup EXIT

    echo "Waiting for MySQL to be ready..."
    for i in $(seq 1 30); do
      if ${mysqlBin}/mysqladmin --socket="$MYSQL_SOCK" -u root ping >/dev/null 2>&1; then
        break
      fi
      if [ "$i" -eq 30 ]; then
        echo "MySQL failed to start within 30 seconds."
        exit 1
      fi
      sleep 1
    done

    ${dbCommands}

    echo "Shutting down MySQL..."
    kill "$MYSQL_PID"
    wait "$MYSQL_PID" 2>/dev/null
    trap - EXIT
    echo "MySQL init complete."
    '' else ''
    echo "MySQL init complete."
    ''}
  '';

  seedProcess = {
    name = "mysql-seed";
    cmd = pkgs.writeShellScript "mysql-seed" ''
      set -euo pipefail
      MYSQL_DIR="$DATA_DIR/mysql"
      SEED_MARKER="$MYSQL_DIR/.needs-seed"

      if [ ! -f "$SEED_MARKER" ]; then
        echo "Databases already seeded, skipping."
        exit 0
      fi

      ${dbCommands}

      rm -f "$SEED_MARKER"
      echo "All databases seeded successfully."
    '';
    after = [ "mysql" ];
    restart = "never";
  };

in {
  scripts = [ initScript ];
  processes = [ mysqlProcess ]
    ++ (if hasDatabases then [ seedProcess ] else []);
  packages = [ package ];
  env = {
    MYSQL_SOCKET = effectiveSocket;
    MYSQL_DATADIR = "$DATA_DIR/mysql";
    MYSQL_PORT = if autoPort then portRange else port;
  };
}
