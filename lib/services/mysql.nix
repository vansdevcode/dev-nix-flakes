# services.mysql - MySQL process-compose process definitions
#
# Arguments:
#   pkgs             - nixpkgs package set
#   package          - MySQL package (default: pkgs.mysql80)
#   port             - port string (default: "3306")
#   skipNetworking   - bind to socket only (default: true)
#   seedDatabase     - database name to create and seed (optional)
#   seedCharset      - charset for seed database (default: "utf8mb4")
#   seedCollation    - collation for seed database (default: "utf8mb4_unicode_ci")
#
# Returns: {
#   processes - attrset of process-compose process definitions
#   packages  - list of packages to include in buildInputs
# }
#
# Expects at runtime:
#   $DATA_DIR - base data directory

{ pkgs
, package ? pkgs.mysql80
, port ? "3306"
, skipNetworking ? true
, seedDatabase ? null
, seedCharset ? "utf8mb4"
, seedCollation ? "utf8mb4_unicode_ci"
}:

let
  mysqlBin = "${package}/bin";

  mysqlProcess = {
    command = pkgs.writeShellScript "mysql-start" ''
      set -euo pipefail
      MYSQL_HOME="$DATA_DIR/mysql"
      DATADIR="$MYSQL_HOME/data"
      mkdir -p "$MYSQL_HOME"

      if [ ! -d "$DATADIR/mysql" ]; then
        echo "Initializing MySQL data directory..."
        ${mysqlBin}/mysqld --initialize-insecure \
          --datadir="$DATADIR" \
          --log-error="$MYSQL_HOME/error.log"
        ${if seedDatabase != null then ''touch "$MYSQL_HOME/.needs-seed"'' else ""}
      fi

      exec ${mysqlBin}/mysqld \
        --datadir="$DATADIR" \
        --socket="$MYSQL_HOME/mysql.sock" \
        --pid-file="$MYSQL_HOME/mysql.pid" \
        --log-error="$MYSQL_HOME/error.log" \
        --port=${port} \
        ${if skipNetworking then "--skip-networking=1" else ""} \
        --bind-address=127.0.0.1
    '';
    readiness_probe = {
      exec = {
        command = pkgs.writeShellScript "mysql-health" ''
          ${mysqlBin}/mysqladmin ping --socket="$DATA_DIR/mysql/mysql.sock" --silent
        '';
      };
      initial_delay_seconds = 2;
      period_seconds = 2;
      timeout_seconds = 5;
      failure_threshold = 10;
    };
    shutdown = {
      command = pkgs.writeShellScript "mysql-shutdown" ''
        ${mysqlBin}/mysqladmin --socket="$DATA_DIR/mysql/mysql.sock" shutdown
      '';
      timeout_seconds = 30;
    };
  };

  seedProcess = {
    command = pkgs.writeShellScript "mysql-seed" ''
      set -euo pipefail
      SEED_MARKER="$DATA_DIR/mysql/.needs-seed"
      SNAPSHOT="$DATA_DIR/db-snapshot.sql"

      if [ ! -f "$SEED_MARKER" ]; then
        echo "Database already seeded, skipping."
        exit 0
      fi

      if [ ! -f "$SNAPSHOT" ]; then
        echo "No snapshot found at $SNAPSHOT, skipping."
        rm -f "$SEED_MARKER"
        exit 0
      fi

      echo "Creating ${seedDatabase} database..."
      ${mysqlBin}/mysql --socket="$DATA_DIR/mysql/mysql.sock" -u root \
        -e "CREATE DATABASE IF NOT EXISTS ${seedDatabase} CHARACTER SET ${seedCharset} COLLATE ${seedCollation};"

      echo "Importing snapshot into ${seedDatabase}..."
      ${mysqlBin}/mysql --socket="$DATA_DIR/mysql/mysql.sock" -u root ${seedDatabase} < "$SNAPSHOT"
      rm -f "$SEED_MARKER"
      echo "Snapshot imported into ${seedDatabase} successfully."
    '';
    depends_on.mysql.condition = "process_healthy";
    availability.restart = "no";
  };

in {
  processes = { mysql = mysqlProcess; }
    // (if seedDatabase != null then { mysql-seed = seedProcess; } else {});
  packages = [ package ];
}
