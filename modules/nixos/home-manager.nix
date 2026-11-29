{
  inputs,
  pkgs,
  config,
  claudeDesktop,
  ...
}: {
  imports = [
    inputs.home-manager.nixosModules.home-manager
  ];

  environment = {
    systemPackages = [pkgs.home-manager];
  };

  # Global Home Manager Integration
  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    # `claudeDesktop` is built per host in flake-parts/hosts.nix; hand it to
    # modules/home so the app package is defined in one place instead of every
    # desktop module re-deriving the upstream override.
    #
    # `lutris` is the gtk2-free override from modules/nixos/gaming.nix. It has to
    # be forwarded explicitly because Home Manager's `programs.lutris` defaults
    # to the plain `pkgs.lutris`, which nixpkgs refuses to evaluate.
    extraSpecialArgs = {
      inherit inputs claudeDesktop;
      inherit (config._module.args) lutris;
    };
    sharedModules = [
      # The fleet vocabulary is declared once in profile.nix and is read from
      # both sides of the NixOS/Home Manager split, so Home Manager needs the
      # declarations too. It is imported here rather than by copying the options
      # into modules/home, which is what the two option modules used to do.
      ./profile.nix
      (inputs.import-tree ../home)
    ];
  };
}
