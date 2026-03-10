{
  description = "Juiced development environment (using dev-flakes)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    # Pinned nixpkgs for Node (no longer in unstable)
    nixpkgs-node.url = "github:NixOS/nixpkgs/nixos-24.05";

    dev-flakes.url = "github:your-org/dev-flakes";
    dev-flakes.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { self, nixpkgs, nixpkgs-node, dev-flakes }:
    let
      supportedSystems = [ "aarch64-darwin" "x86_64-darwin" "x86_64-linux" "aarch64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      lib = dev-flakes.lib;
    in
    {
      devShells = forAllSystems (system:
        let
          pkgs = import nixpkgs { inherit system; };
          pkgsNode = import nixpkgs-node { inherit system; };

          # --- PHP + FrankenPHP ---
          php = lib.mkPhp {
            inherit pkgs;
            version = "84";
            extensions = [ "bcmath" "intl" "soap" "sockets" "mbstring" "redis" ];
            extraConfig = ''
              memory_limit = 512M
            '';
          };

          # --- Constants ---
          mysqlPort = "33060";
          redisPort = "63790";

          # --- Services ---
          frankenphp = lib.services.frankenphp {
            inherit pkgs php;
            name = "juiced";
            listen = { socket = "$DATA_DIR/frankenphp-juiced.sock"; };
          };

          mysql = lib.services.mysql {
            inherit pkgs;
            port = mysqlPort;
            seedDatabase = "juiced_base";
          };

          redis = lib.services.redis {
            inherit pkgs;
            port = redisPort;
          };

          # --- Service managers ---
          shared = lib.mkServiceManager {
            inherit pkgs;
            name = "shared";
            processes = mysql.processes // redis.processes;
          };

          worktree = lib.mkServiceManager {
            inherit pkgs;
            name = "worktree";
            processes = frankenphp.processes;
          };

          # --- DB utilities ---
          dbUtils = lib.mkDbUtils { inherit pkgs; };

        in
        {
          default = pkgs.mkShell {
            buildInputs = [
              php
              php.packages.composer
              pkgsNode.nodejs_20
              pkgs.process-compose
            ] ++ frankenphp.packages
              ++ mysql.packages
              ++ redis.packages
              ++ shared.scripts
              ++ worktree.scripts
              ++ dbUtils.scripts;

            shellHook = lib.mkShellHook {
              projectMarker = ".local/flake.nix";
              exports = {
                MYSQL_PORT = mysqlPort;
                MYSQL_SOCKET = "$DATA_DIR/mysql/mysql.sock";
                MYSQL_DATADIR = "$DATA_DIR/mysql";
                REDIS_PORT = redisPort;
                REDIS_DATADIR = "$DATA_DIR/redis";
              };
              perWorktree = {
                VITE_PORT = { min = 10000; max = 60000; };
                FRANKENPHP_SOCKET = "$DATA_DIR/frankenphp-$(basename \"$PWD\").sock";
              };
              banner = {
                title = "Juiced dev environment";
                lines = [
                  "PHP:        $(php --version | head -1)"
                  "Node:       $(node --version)"
                  "MySQL:      $(mysql --version)"
                  "FrankenPHP: $(frankenphp version 2>&1 | head -1)"
                  ""
                  "Commands:"
                  "  start-shared      Start shared services in background (--foreground for debug)"
                  "  stop-shared       Stop shared services"
                  "  start-worktree    Start per-worktree services (--foreground for debug)"
                  "  stop-worktree     Stop per-worktree services"
                  "  clone-db          Clone a database (clone-db <source> <new_name>)"
                  "  delete-db         Drop a database (delete-db <db_name>)"
                ];
              };
            };
          };
        }
      );
    };
}
