# services.frankenphp - FrankenPHP devtree process definition
#
# Generates a Caddyfile and runs FrankenPHP as a devtree service.
# Can bind to either a unix socket or a TCP port.
#
# Arguments:
#   pkgs        - nixpkgs package set
#   php         - PHP derivation (from mkPhp)
#   name        - instance name, used in process name and socket filename
#   port        - port string (default: null = socket mode); set to "auto"
#                 for hash-based per-worktree port allocation within portRange
#   portRange   - { min, max } range for auto port (default: 8000–8999)
#   socket      - unix socket path (default: /tmp/frankenphp-<name>-<hash>.sock
#                 derived from $PWD); ignored when port is set
#   host        - bind host for TCP mode (default: "127.0.0.1")
#   root        - document root relative to working dir (default: "public/")
#   extraGlobal - extra lines for the Caddyfile global block (default: "")
#   extraSite   - extra lines for the Caddyfile site block (default: "")
#   workingDir  - working directory for the process (default: ".")
#   domain      - list of domain strings for devtree (default: [])
#                 e.g. ["jui-637.juiced.test" "galactic.jui-637.juiced.test"]
#
# Returns: {
#   processes  - list of devtree process definitions
#   packages   - list of packages to include in buildInputs
#   caddyfile  - generated Caddyfile derivation
#   env        - attrset of environment variables for mkShellHook exports
# }
#
# Expects at runtime:
#   $DATA_DIR - base data directory

{ pkgs
, php
, name
, port ? null
, portRange ? { min = 8000; max = 8999; }
, socket ? null
, host ? "127.0.0.1"
, root ? "public/"
, extraGlobal ? ""
, extraSite ? ""
, workingDir ? "."
, domain ? []
}:

let
  frankenphp = (pkgs.frankenphp.override {
    php = php;
  }).overrideAttrs (oldAttrs: {
    phpEmbedWithZts = php;
    phpUnwrapped = php.unwrapped;
    phpConfig = "${php.unwrapped.dev}/bin/php-config";
  });

  useSocket = port == null;
  autoPort = port == "auto";
  effectivePort = if autoPort then "$FRANKENPHP_PORT" else port;
  hasSocket = socket != null;
  randomString = builtins.substring 0 8 (builtins.hashString "sha256" name);
  effectiveSocket = if hasSocket then socket else "/tmp/frankenphp-${name}-${randomString}.sock";

  socketPlaceholder = "@@FRANKENPHP_SOCKET@@";

  bindDirective =
    if useSocket then "bind unix/${socketPlaceholder}"
    else "bind ${host}";

  siteAddress =
    if useSocket then ":0"
    else if autoPort then ":${socketPlaceholder}"
    else ":${port}";

  # @see https://github.com/php/frankenphp/blob/main/caddy/frankenphp/Caddyfile
  caddyfile = pkgs.writeText "frankenphp-${name}-Caddyfile" ''
    {
        skip_install_trust

        {$CADDY_GLOBAL_OPTIONS}

        frankenphp {
            {$FRANKENPHP_CONFIG}
        }

        servers {
            trusted_proxies static private_ranges
        }

        ${extraGlobal}
    }

    {$CADDY_EXTRA_CONFIG}

    ${siteAddress} {
        ${bindDirective}

        root ${root}
        encode zstd br gzip

        {$CADDY_SERVER_EXTRA_DIRECTIVES}

        php_server {
           env HTTPS on
        }
        ${extraSite}
    }
  '';

  needsSed = useSocket || autoPort;

  sedExpr =
    if useSocket then ''"s|${socketPlaceholder}|${effectiveSocket}|g"''
    else ''"s|${socketPlaceholder}|$FRANKENPHP_PORT|g"'';

in {
  processes = [
    ({
      name = "${name}";
      cmd = pkgs.writeShellScript "${name}-start" (''
        exec ${frankenphp}/bin/frankenphp run --adapter caddyfile --config ''
        + (if needsSed then ''
        <(${pkgs.gnused}/bin/sed ${sedExpr} ${caddyfile})
        '' else ''"${caddyfile}"
        ''));
      restart = "on_failure";
    } // (if useSocket then { socket = effectiveSocket; }
         else if autoPort then { envFromShell = [ "FRANKENPHP_PORT" ]; }
         else { inherit port; })
      // (if domain != [] then { inherit domain; } else {}))
  ];
  packages = [ frankenphp ];
  inherit caddyfile;
  env = let
    prefix = "FRANKENPHP_${pkgs.lib.toUpper name}";
  in if useSocket
    then { "${prefix}_SOCKET" = effectiveSocket; }
    else { "${prefix}_PORT" = if autoPort then portRange else port; };
}
