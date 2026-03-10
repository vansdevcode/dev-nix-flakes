# mkFrankenPhp - Build FrankenPHP using a custom PHP derivation
#
# Arguments:
#   pkgs - nixpkgs package set
#   php  - PHP derivation (from mkPhp)
#
# Returns: FrankenPHP derivation

{ pkgs, php }:

(pkgs.frankenphp.override {
  php = php;
}).overrideAttrs (oldAttrs: {
  phpEmbedWithZts = php;
  phpUnwrapped = php.unwrapped;
  phpConfig = "${php.unwrapped.dev}/bin/php-config";
})
