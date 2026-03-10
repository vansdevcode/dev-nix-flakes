# Aggregates all lib modules into a single namespace
#
# Usage: lib = import ./lib;
# Then:  lib.mkPhp { ... }, lib.services.mysql { ... }, etc.

{
  mkPhp = import ./mkPhp.nix;
  mkFrankenPhp = import ./mkFrankenPhp.nix;
  mkServiceManager = import ./mkServiceManager.nix;
  mkDbUtils = import ./mkDbUtils.nix;
  mkShellHook = import ./mkShellHook.nix;

  services = {
    frankenphp = import ./services/frankenphp.nix;
    mysql = import ./services/mysql.nix;
    redis = import ./services/redis.nix;
  };
}
