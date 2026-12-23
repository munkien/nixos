{inputs, ...}: let
  # Every host is a directory under hosts/ containing a default.nix.
  #
  # This module used to hold a separate table listing each host's system and
  # tags. That table disagreed with the host files themselves: a host's
  # `my.desktop.enable` and its entry in the table described the same fact in
  # two places, and `tags` was read by nothing. The inventory now comes from the
  # filesystem, and the only fact a host must state twice is its hostname,
  # which nixpkgs needs before the configuration can be evaluated.
  hasDefault = name: builtins.pathExists (../hosts + "/${name}/default.nix");

  names = builtins.filter hasDefault (builtins.attrNames (builtins.readDir ../hosts));

  # Hosts are discovered, but their platform has to be stated once, because
  # nixpkgs needs a platform before a host's configuration can be evaluated.
  # This is the one entry that must be added when introducing a host; everything
  # else about the host lives in its own directory.
  platforms = {
    pc-anders = "x86_64-linux";
    server-home-1 = "x86_64-linux";
  };

  # Claude Desktop (the Electron Linux build of the official app).
  #
  # Upstream k3d3/claude-desktop-linux-flake is pinned to nixpkgs-unstable and
  # calls `nodePackages.asar`, which current nixpkgs removed:
  #   error: nodePackages has been removed. Many packages are now available at
  #   the top level (e.g. `pkgs.package-name`).
  # Pinning a second nixpkgs just for this package would drag another Electron
  # and glibc into the fleet, so the derivation is re-called against this repo's
  # pkgs with the one broken argument replaced. Upstream's `claude-desktop.nix`
  # takes exactly the arguments listed below; re-read it when bumping the input.
  #
  # The result is the plain `claude-desktop` package — the app does not need an
  # FHS root to run, so upstream's `-with-fhs` variant is not used.
  mkClaudeDesktop = pkgs: let
    upstream = inputs.claude-desktop.packages.${pkgs.stdenv.hostPlatform.system};
  in
    pkgs.callPackage "${inputs.claude-desktop}/pkgs/claude-desktop.nix" {
      inherit (upstream) patchy-cnb;
      inherit (pkgs) p7zip icoutils makeDesktopItem makeWrapper imagemagick perl;
      nodePackages.asar = pkgs.asar;
    };

  mkHost = name:
    inputs.nixpkgs.lib.nixosSystem {
      specialArgs = {inherit inputs;};
      modules = [
        ../hosts/${name}
        {networking.hostName = name;}
        # Set hostPlatform rather than passing `system =`: `system` only sets
        # nixpkgs.system, which nixos-facter's mkDefault hostPlatform (from
        # facter.json) silently overrode, so the table above decided nothing.
        # At normal priority the table wins, and a facter.json that disagrees
        # is no longer picked up without anyone noticing.
        {nixpkgs.hostPlatform = platforms.${name};}
        (inputs.import-tree ../modules/nixos)
        # `_module.args` rather than `specialArgs` so the package is evaluated
        # from the host's own `pkgs`, which is the only way the unfree
        # `claude-desktop` inherits the final configuration's settings. Only
        # hosts that ask for it (my.claudeDesktop.enable) ever force it.
        # `pkgs.appendOverlays` keeps the configuration's settings — importing
        # `inputs.nixpkgs` directly would lose allowUnfree and the fleet
        # overlays, which is what the other flakes in this repo get wrong.
        ({pkgs, ...}: {_module.args.claudeDesktop = mkClaudeDesktop pkgs;})
      ];
    };
in {
  # A host directory with no platform entry would be silently skipped, which is
  # worse than a broken build: the host would simply cease to exist. Fail loudly.
  flake.nixosConfigurations = assert inputs.nixpkgs.lib.assertMsg (names == builtins.attrNames platforms)
  "hosts/ and the platforms table disagree: ${toString names} vs ${toString (builtins.attrNames platforms)}";
    builtins.listToAttrs (
      map (name: {
        inherit name;
        value = mkHost name;
      })
      names
    );
}
