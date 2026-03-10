# dev-flakes

Composable Nix flake library for local development environments. Provides reusable building blocks for PHP apps with MySQL, Redis, and process-compose service orchestration.

## Quick start

Add dev-flakes as a flake input and use `lib` to compose your dev shell:

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    dev-flakes.url = "github:your-org/dev-flakes";
    dev-flakes.inputs.nixpkgs.follows = "nixpkgs"; # share the same nixpkgs
  };

  outputs = { self, nixpkgs, dev-flakes }:
    let
      supportedSystems = [ "aarch64-darwin" "x86_64-darwin" "x86_64-linux" "aarch64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs supportedSystems;
      lib = dev-flakes.lib;
    in {
      devShells = forAllSystems (system:
        let
          pkgs = import nixpkgs { inherit system; };

          php = lib.mkPhp {
            inherit pkgs;
            extensions = [ "bcmath" "intl" "redis" ];
            extraConfig = "memory_limit = 512M";
          };

          mysql = lib.services.mysql { inherit pkgs; port = "33060"; };
          redis = lib.services.redis { inherit pkgs; port = "63790"; };

          shared = lib.mkServiceManager {
            inherit pkgs;
            name = "shared";
            processes = mysql.processes // redis.processes;
          };

          dbUtils = lib.mkDbUtils { inherit pkgs; };
        in {
          default = pkgs.mkShell {
            buildInputs = [ php php.packages.composer ]
              ++ mysql.packages ++ redis.packages
              ++ shared.scripts ++ dbUtils.scripts;

            shellHook = lib.mkShellHook {
              exports = {
                MYSQL_PORT = "33060";
                MYSQL_SOCKET = "$DATA_DIR/mysql/mysql.sock";
              };
            };
          };
        }
      );
    };
}
```

See `examples/juiced/flake.nix` for a full working example.

### Pinning versions

```nix
# Pin to a tag
dev-flakes.url = "github:your-org/dev-flakes/v1.0.0";

# Pin to a commit
dev-flakes.url = "github:your-org/dev-flakes/abc123def";
```

### Updating in consumer projects

When dev-flakes has new changes, update the lock in your consumer project:

```sh
nix flake update dev-flakes
```

## Runtime conventions

All modules expect a `$DATA_DIR` environment variable at runtime, set automatically by `mkShellHook`. By default, `DATA_DIR` points to `$PROJECT_DIR/.local/nix/data`, keeping all nix runtime artifacts under `.local/nix/` — a single gitignore entry covers everything:

```gitignore
.local/nix/
```

Directory layout:

```
.local/
├── flake.nix              # git-tracked (config)
├── flake.lock             # git-tracked (config)
└── nix/                   # git-ignored (all runtime artifacts)
    └── data/              # $DATA_DIR
        ├── mysql/
        │   ├── data/          # MySQL data directory
        │   ├── mysql.sock     # Unix socket
        │   ├── mysql.pid
        │   └── error.log
        ├── redis/             # Redis data directory
        ├── db-snapshot.sql    # Optional: seed snapshot for mysql-seed
        ├── shared.log         # process-compose log (name depends on mkServiceManager)
        └── pc-shared.sock     # process-compose unix socket
```

## API reference

### `lib.mkPhp`

Builds a PHP derivation with custom extensions and php.ini config.

```nix
lib.mkPhp {
  pkgs;                          # required
  version = "84";                # default: "84" (maps to pkgs.php84)
  extensions = [ "redis" ];      # default: [] (added on top of default extensions)
  extraConfig = "memory_limit = 512M";  # default: ""
}
# Returns: PHP derivation
#   .packages.composer  - Composer
#   .unwrapped          - unwrapped PHP (for FrankenPHP)
```

### `lib.mkFrankenPhp`

Builds FrankenPHP using a custom PHP derivation. Handles the `overrideAttrs` needed to wire ZTS embed, unwrapped PHP, and php-config.

```nix
lib.mkFrankenPhp {
  pkgs;   # required
  php;    # required - PHP derivation from mkPhp
}
# Returns: FrankenPHP derivation
```

### `lib.services.frankenphp`

Generates a Caddyfile and a process-compose process definition for FrankenPHP. Can bind to either a unix socket or a TCP port.

```nix
lib.services.frankenphp {
  pkgs;                    # required
  php;                     # required - PHP derivation from mkPhp
  name = "myapp";          # required - instance name (used in process name and Caddyfile)
  listen;                  # required - binding config (see below)
  root = "public/";        # default: "public/"
  extraGlobal = "";        # default: "" (extra lines inside the Caddyfile global block)
  extraSite = "";          # default: "" (extra lines inside the Caddyfile site block)
  workingDir = ".";        # default: "." (working directory for the process)
}
# Returns: {
#   processes  - { frankenphp-<name> = ...; }
#   packages   - [ frankenphp ]  (built with the provided php)
#   caddyfile  - generated Caddyfile derivation
# }
```

The `listen` parameter accepts two shapes:

```nix
# Unix socket
listen = { socket = "$DATA_DIR/frankenphp-myapp.sock"; };

# TCP port (host defaults to "127.0.0.1")
listen = { port = "8080"; };
listen = { port = "8080"; host = "0.0.0.0"; };
```

Generated Caddyfile (unix socket):

```caddyfile
{
    frankenphp
    servers {
        trusted_proxies static private_ranges
    }
}

:0 {
    bind unix/$DATA_DIR/frankenphp-myapp.sock

    root public/
    encode zstd br gzip

    php_server {
       try_files {path} index.php
       env HTTPS on
    }
}
```

Generated Caddyfile (TCP port):

```caddyfile
{
    frankenphp
    servers {
        trusted_proxies static private_ranges
    }
}

:8080 {
    bind 127.0.0.1

    root public/
    encode zstd br gzip

    php_server {
       try_files {path} index.php
       env HTTPS on
    }
}
```

The health check adapts automatically: socket existence check for unix sockets, HTTP request for TCP.

**Runtime env:** `$DATA_DIR` (when `listen.socket` references it)

### `lib.services.mysql`

Generates process-compose process definitions for MySQL with automatic data directory initialization, health checks, graceful shutdown, and optional database seeding from a SQL snapshot.

```nix
lib.services.mysql {
  pkgs;                                 # required
  package = pkgs.mysql80;               # default: pkgs.mysql80
  port = "3306";                        # default: "3306"
  skipNetworking = true;                # default: true (socket-only, no TCP)
  seedDatabase = "my_app";              # default: null (no seeding)
  seedCharset = "utf8mb4";              # default: "utf8mb4"
  seedCollation = "utf8mb4_unicode_ci"; # default: "utf8mb4_unicode_ci"
}
# Returns: {
#   processes  - attrset to merge into mkServiceManager
#                { mysql = ...; mysql-seed = ...; }  (seed only if seedDatabase is set)
#   packages   - [ mysql80 ]  (add to buildInputs for CLI access)
# }
```

When `seedDatabase` is set, a `mysql-seed` process runs after MySQL is healthy. It looks for `$DATA_DIR/db-snapshot.sql` and imports it into the named database on first init.

**Runtime env:** `$DATA_DIR`

### `lib.services.redis`

Generates a process-compose process definition for Redis with a health check.

```nix
lib.services.redis {
  pkgs;                    # required
  package = pkgs.redis;   # default: pkgs.redis
  port = "6379";           # default: "6379"
}
# Returns: {
#   processes  - { redis = ...; }
#   packages   - [ redis ]
# }
```

**Runtime env:** `$DATA_DIR`

### `lib.mkServiceManager`

Wraps one or more service processes into a process-compose group with `start-<name>` and `stop-<name>` CLI commands. Services communicate via a unix socket under `$DATA_DIR`.

```nix
lib.mkServiceManager {
  pkgs;                    # required
  name = "shared";         # required - produces start-shared / stop-shared
  processes;               # required - merged attrset from services (e.g. mysql.processes // redis.processes)
  pcVersion = "0.5";       # default: "0.5"
  strict = true;           # default: true
}
# Returns: {
#   scripts              - [ start-<name> stop-<name> ]  (add to buildInputs)
#   processComposeConfig - derivation of the generated YAML
# }
```

The start script supports `--foreground` for interactive debugging. Without it, services run detached.

**Runtime env:** `$DATA_DIR`

### `lib.mkDbUtils`

Generates `clone-db` and `delete-db` CLI scripts for MySQL databases.

```nix
lib.mkDbUtils {
  pkgs;                                 # required
  package = pkgs.mysql80;               # default: pkgs.mysql80
  charset = "utf8mb4";                  # default: "utf8mb4"
  collation = "utf8mb4_unicode_ci";     # default: "utf8mb4_unicode_ci"
}
# Returns: {
#   scripts - [ clone-db delete-db ]
# }
```

Usage:
```sh
clone-db source_db new_db   # create new_db and copy all data from source_db
delete-db old_db            # drop old_db
```

**Runtime env:** `$MYSQL_SOCKET`

### `lib.mkShellHook`

Generates a shell hook string that discovers the project root, sets up `$DATA_DIR`, exports environment variables, and optionally allocates deterministic per-worktree ports and prints a welcome banner.

```nix
lib.mkShellHook {
  projectMarker = ".local/flake.nix";   # default: "flake.nix"
  dataDir = ".local/nix/data";          # default: ".local/nix/data" (relative to PROJECT_DIR)

  exports = {                            # default: {}
    MYSQL_PORT = "33060";
    MYSQL_SOCKET = "$DATA_DIR/mysql/mysql.sock";
  };

  perWorktree = {                        # default: {}
    # Port range: deterministic port derived from a hash of $PWD
    VITE_PORT = { min = 10000; max = 60000; };
    # String: evaluated per-worktree (can reference $PWD, $DATA_DIR, etc.)
    FRANKENPHP_SOCKET = "$DATA_DIR/frankenphp-$(basename \"$PWD\").sock";
  };

  banner = {                             # default: null (no banner)
    title = "My project";
    lines = [
      "PHP: $(php --version | head -1)"
      ""
      "Commands:"
      "  start-shared   Start services"
    ];
  };
}
# Returns: shell hook string (pass directly to shellHook)
```

The hook walks up from `$PWD` looking for `projectMarker` to set `$PROJECT_DIR`, then derives `$DATA_DIR` as `$PROJECT_DIR/<dataDir>`. The directory is created automatically. This works correctly inside git worktrees where `$PWD` differs from the project root.

## Composing services

The key pattern is that each `lib.services.*` returns `{ processes; packages; }`. Merge the `processes` attrsets and pass them to `mkServiceManager`:

```nix
let
  mysql = lib.services.mysql { inherit pkgs; port = "33060"; };
  redis = lib.services.redis { inherit pkgs; port = "63790"; };

  shared = lib.mkServiceManager {
    inherit pkgs;
    name = "shared";
    processes = mysql.processes // redis.processes;
  };
in {
  buildInputs = mysql.packages ++ redis.packages ++ shared.scripts;
}
```

This produces `start-shared` (launches MySQL + Redis via process-compose) and `stop-shared`.

## Adding your own services

Any service that follows the `{ processes; packages; }` convention can be composed:

```nix
let
  meilisearch = {
    processes = {
      meilisearch = {
        command = pkgs.writeShellScript "meili-start" ''
          exec ${pkgs.meilisearch}/bin/meilisearch \
            --db-path "$DATA_DIR/meilisearch" \
            --http-addr 127.0.0.1:7700
        '';
        readiness_probe = {
          exec.command = pkgs.writeShellScript "meili-health" ''
            ${pkgs.curl}/bin/curl -sf http://127.0.0.1:7700/health
          '';
          initial_delay_seconds = 2;
          period_seconds = 2;
        };
      };
    };
    packages = [ pkgs.meilisearch ];
  };

  shared = lib.mkServiceManager {
    inherit pkgs;
    name = "shared";
    processes = mysql.processes // redis.processes // meilisearch.processes;
  };
in { ... }
```
