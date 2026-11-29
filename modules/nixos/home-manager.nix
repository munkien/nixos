{
  inputs,
  pkgs,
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
    extraSpecialArgs = {inherit inputs claudeDesktop;};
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
