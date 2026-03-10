# services.frankenphp - FrankenPHP process-compose process definition
#
# Generates a Caddyfile and runs FrankenPHP as a process-compose service.
# Can bind to either a unix socket or a TCP port.
#
# Arguments:
#   pkgs        - nixpkgs package set
#   php         - PHP derivation (from mkPhp)
#   name        - instance name, used in process name and socket filename
#   listen      - binding config, one of:
#                   { socket = "$DATA_DIR/frankenphp-debug.sock"; }   (unix socket)
#                   { port = "8080"; host = "127.0.0.1"; }            (TCP, host defaults to "127.0.0.1")
#   root        - document root relative to working dir (default: "public/")
#   extraGlobal - extra lines for the Caddyfile global block (default: "")
#   extraSite   - extra lines for the Caddyfile site block (default: "")
#   workingDir  - working directory for the process (default: ".")
#
# Returns: {
#   processes  - attrset of process-compose process definitions
#   packages   - list of packages to include in buildInputs
#   caddyfile  - generated Caddyfile derivation
# }
#
# Expects at runtime:
#   $DATA_DIR - base data directory (when listen.socket references it)

{ pkgs
, php
, name
, listen
, root ? "public/"
, extraGlobal ? ""
, extraSite ? ""
, workingDir ? "."
}:

let
  frankenphp = (pkgs.frankenphp.override {
    php = php;
  }).overrideAttrs (oldAttrs: {
    phpEmbedWithZts = php;
    phpUnwrapped = php.unwrapped;
    phpConfig = "${php.unwrapped.dev}/bin/php-config";
  });

  isSocket = listen ? socket;
  host = listen.host or "127.0.0.1";

  bindDirective =
    if isSocket then "bind unix/${listen.socket}"
    else "bind ${host}";

  siteAddress =
    if isSocket then ":0"
    else ":${listen.port}";

  caddyfile = pkgs.writeText "frankenphp-${name}-Caddyfile" ''
    {
        frankenphp
        servers {
            trusted_proxies static private_ranges
        }
        ${extraGlobal}
    }

    ${siteAddress} {
        ${bindDirective}

        root ${root}
        encode zstd br gzip

        php_server {
           try_files {path} index.php
           env HTTPS on
        }
        ${extraSite}
    }
  '';

  healthCheck =
    if isSocket then ''
      [ -S "${listen.socket}" ]
    ''
    else ''
      ${pkgs.curl}/bin/curl -sf http://${host}:${listen.port}/ -o /dev/null
    '';

in {
  processes = {
    "frankenphp-${name}" = {
      command = pkgs.writeShellScript "frankenphp-${name}-start" ''
        exec ${frankenphp}/bin/frankenphp run --config ${caddyfile}
      '';
      working_dir = workingDir;
      readiness_probe = {
        exec = {
          command = pkgs.writeShellScript "frankenphp-${name}-health" healthCheck;
        };
        initial_delay_seconds = 2;
        period_seconds = 2;
        timeout_seconds = 3;
        failure_threshold = 10;
      };
    };
  };
  packages = [ frankenphp ];
  inherit caddyfile;
}
