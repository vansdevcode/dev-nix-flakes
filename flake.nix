{
  description = "Reusable dev environment building blocks";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs = { self, nixpkgs }:
    {
      lib = import ./lib;
    };
}
