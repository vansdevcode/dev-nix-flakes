# mkDbUtils - Database utility scripts (clone, delete)
#
# Arguments:
#   pkgs    - nixpkgs package set
#   package - MySQL package (default: pkgs.mysql80)
#   charset - default charset for new databases (default: "utf8mb4")
#   collation - default collation (default: "utf8mb4_unicode_ci")
#
# Returns: {
#   scripts - list of derivations [cloneDb, deleteDb]
# }
#
# Expects at runtime:
#   $MYSQL_SOCKET - path to MySQL unix socket

{ pkgs
, package ? pkgs.mysql80
, charset ? "utf8mb4"
, collation ? "utf8mb4_unicode_ci"
}:

let
  mysqlBin = "${package}/bin";

  cloneDb = pkgs.writeShellScriptBin "clone-db" ''
    set -euo pipefail
    if [ $# -lt 2 ]; then
      echo "Usage: clone-db <source_name> <new_name>"
      exit 1
    fi
    SOURCE="$1"
    TARGET="$2"
    echo "Cloning database: $SOURCE -> $TARGET"
    ${mysqlBin}/mysql --socket="$MYSQL_SOCKET" -u root \
      -e "CREATE DATABASE IF NOT EXISTS \`$TARGET\` CHARACTER SET ${charset} COLLATE ${collation};"
    ${mysqlBin}/mysqldump --socket="$MYSQL_SOCKET" -u root --single-transaction "$SOURCE" \
      | ${mysqlBin}/mysql --socket="$MYSQL_SOCKET" -u root "$TARGET"
    echo "Done."
  '';

  deleteDb = pkgs.writeShellScriptBin "delete-db" ''
    set -euo pipefail
    if [ $# -lt 1 ]; then
      echo "Usage: delete-db <db_name>"
      exit 1
    fi
    DB="$1"
    echo "Dropping database: $DB"
    ${mysqlBin}/mysql --socket="$MYSQL_SOCKET" -u root \
      -e "DROP DATABASE IF EXISTS \`$DB\`;"
    echo "Done."
  '';

in {
  scripts = [ cloneDb deleteDb ];
}
