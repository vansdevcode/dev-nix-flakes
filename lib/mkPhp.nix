# mkPhp - Build a PHP derivation with custom extensions and config
#
# Arguments:
#   pkgs          - nixpkgs package set
#   version       - PHP version string, e.g. "84" for php84 (default: "84")
#   extensions    - list of extension name strings to enable on top of defaults
#   extraConfig   - php.ini directives as a string
#
# Returns: PHP derivation (with .packages.composer, .unwrapped, etc.)

{ pkgs
, version ? "84"
, extensions ? []
, extraConfig ? ""
}:

let
  phpBase = pkgs.${"php${version}"};

  phpWithConfig = phpBase.buildEnv {
    inherit extraConfig;
  };
in
  phpWithConfig.withExtensions ({ enabled, all }:
    enabled ++ map (name: all.${name}) extensions
  )
