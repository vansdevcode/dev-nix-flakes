# Development Guide

How to develop, test, and publish changes to dev-flakes.

## Repository structure

```
flakes/
├── flake.nix              # Main flake — exports lib namespace
├── flake.lock
├── lib/
│   ├── default.nix        # Aggregates all modules into lib.*
│   ├── mkPhp.nix          # PHP builder
│   ├── mkFrankenPhp.nix   # FrankenPHP builder
│   ├── mkServiceManager.nix  # process-compose start/stop script generator
│   ├── mkDbUtils.nix      # clone-db / delete-db scripts
│   ├── mkShellHook.nix    # Shell hook generator
│   └── services/
│       ├── mysql.nix      # MySQL process-compose definition
│       └── redis.nix      # Redis process-compose definition
└── examples/
    └── juiced/            # Full working example
        └── flake.nix
```

## Adding a new service module

Services live in `lib/services/` and follow a consistent interface:

```nix
# lib/services/myservice.nix

{ pkgs
, package ? pkgs.myservice
, port ? "9000"
}:

{
  # process-compose process definitions — merged into mkServiceManager
  processes = {
    myservice = {
      command = pkgs.writeShellScript "myservice-start" ''
        mkdir -p "$DATA_DIR/myservice"
        exec ${package}/bin/myservice --port ${port} --data-dir "$DATA_DIR/myservice"
      '';
      readiness_probe = {
        exec.command = pkgs.writeShellScript "myservice-health" ''
          ${pkgs.curl}/bin/curl -sf http://127.0.0.1:${port}/health
        '';
        initial_delay_seconds = 2;
        period_seconds = 2;
        timeout_seconds = 3;
        failure_threshold = 5;
      };
    };
  };

  # packages to include in buildInputs (for CLI access)
  packages = [ package ];
}
```

### Conventions

- **Arguments**: always take `pkgs` as the first argument; use `package` for overridable package selection; use sensible defaults for everything else.
- **Runtime env**: use `$DATA_DIR` for persistent data. The consumer's `mkShellHook` sets this automatically.
- **Return shape**: always return `{ processes; packages; }` so the service composes with `mkServiceManager`.
- **Health checks**: include a `readiness_probe` so dependent processes can wait for the service.
- **Scripts**: use `pkgs.writeShellScript` (not `writeShellScriptBin`) for process commands — they run inside process-compose, not as user-facing CLI tools.

### Register the module

Add it to `lib/default.nix`:

```nix
{
  # ... existing modules ...
  services = {
    mysql = import ./services/mysql.nix;
    redis = import ./services/redis.nix;
    myservice = import ./services/myservice.nix;  # add here
  };
}
```

## Adding a new lib module

Lib modules live directly in `lib/` and can return anything (functions, attrsets, strings). Follow the pattern of existing modules:

1. Create `lib/mkMyThing.nix` with a comment header documenting arguments and return value.
2. Register it in `lib/default.nix`.
3. Add an entry to the API reference in `README.md`.

## Testing changes locally

### Validate the flake evaluates

```sh
cd flakes/
nix flake check
```

This checks that `flake.nix` evaluates without errors and all outputs have valid types.

### Test with a consumer project locally

While developing, point a consumer project at your local checkout instead of GitHub:

```nix
# In the consumer's flake.nix (temporary, don't commit)
dev-flakes.url = "path:/absolute/path/to/flakes";
```

Then in the consumer project:

```sh
nix flake update dev-flakes
nix develop
```

Changes to the flakes directory are picked up immediately (Nix reads the git tree, so you need to `git add` new files but don't need to commit).

### Test the example

```sh
cd flakes/examples/juiced

# Point to local during development
# (edit flake.nix: dev-flakes.url = "path:../../";)
nix flake update dev-flakes
nix flake check
```

## Publishing changes

### 1. Commit and push

```sh
cd flakes/
git add -A
git commit -m "Add myservice module"
git push
```

### 2. Tag a release (optional but recommended)

```sh
git tag v1.1.0
git push --tags
```

Consumer projects can then pin to the tag:

```nix
dev-flakes.url = "github:your-org/dev-flakes/v1.1.0";
```

### 3. Update consumer projects

In each consumer project that should pick up the changes:

```sh
# Update just dev-flakes (keeps other inputs at their current versions)
nix flake update dev-flakes

# Verify it works
nix develop

# Commit the updated lock
git add flake.lock
git commit -m "Update dev-flakes"
```

If you tagged a release, update the URL in the consumer's `flake.nix` first, then run `nix flake update dev-flakes`.

## Gotchas

- **git add required**: Nix flakes only see files tracked by git. If you add a new `.nix` file, you must `git add` it before `nix flake check` or `nix develop` will see it.
- **flake.lock in examples**: The `examples/juiced/flake.lock` is committed for reproducibility. After changing lib modules, run `nix flake update dev-flakes` inside the example directory to update it.
- **nixpkgs.follows**: Consumer projects should use `dev-flakes.inputs.nixpkgs.follows = "nixpkgs"` to avoid downloading nixpkgs twice.
- **process-compose JSON**: `mkServiceManager` generates JSON (which process-compose accepts as YAML). If you need YAML-specific features, you'll need to add a YAML generator or use `pkgs.writeText` with raw YAML strings.
