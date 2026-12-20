{
  pkgs,
  lib,
  config,
  ...
}: let
  # Lutris ships a gtk2 entry in its 32-bit FHS environment (`multiPkgs`), left
  # over from when Lutris itself was GTK2. Nothing else in the FHS tree needs
  # it: the 64-bit `targetPkgs` list has no gtk2 at all.
  #
  # nixpkgs now treats gtk2 as a hard error — "Refusing to evaluate package
  # 'gtk+-2.24.33' ... broken: gtk2 will be removed ... before NixOS 27.05" —
  # so merely evaluating lutris, let alone switching to it, fails. The
  # package's own `overrideAttrs` cannot fix this: `passthru.args` has already
  # forced `multiPkgs` by the time an override is applied. Re-calling
  # `buildFHSEnv` with the original arguments minus that one entry is the same
  # shape as mkClaudeDesktop in flake-parts/hosts.nix.
  #
  # Re-read upstream's package.nix when bumping nixpkgs; if gtk2 is dropped
  # there, this override can go.
  #
  # `lib.makeOverridable` keeps `.override` working: Home Manager's
  # programs.lutris calls `package.override { steamSupport = ...; extraPkgs =
  # ...; }`, and those arguments exist on upstream's buildFHSEnv call. Wrapping
  # here means the gtk2 fix survives that override instead of being replaced by
  # a call that lacks it.
  lutris =
    lib.makeOverridable (
      {
        extraPkgs ? _: [],
        steamSupport ? true,
      }:
        pkgs.buildFHSEnv (
          let
            args = pkgs.lutris.passthru.args;
            original = args.targetPkgs pkgs;
          in
            builtins.removeAttrs args ["multiPkgs" "targetPkgs"]
            // {
              targetPkgs = _:
                original
                ++ lib.optional steamSupport pkgs.steam
                ++ extraPkgs pkgs;
              multiPkgs = p:
                builtins.filter (x: (x.pname or "") != "gtk+") (args.multiPkgs p);
            }
        )
    )
    {};
in
  lib.mkIf config.my.gaming.enable {
    # Exposed to Home Manager as a module argument, so users/*/home.nix can set
    # `programs.lutris.package` without re-deriving the override — the same
    # mechanism flake-parts/hosts.nix uses for claudeDesktop.
    _module.args.lutris = lutris;

    programs = {
      steam = {
        enable = true;

        remotePlay.openFirewall = true;
        dedicatedServer.openFirewall = true;
        localNetworkGameTransfers.openFirewall = true;

        extraCompatPackages = [];
      };

      gamemode.enable = true;
      gamescope.enable = true;
    };

    hardware.graphics = {
      enable = true;
      enable32Bit = true;
      extraPackages = with pkgs; [
        rocmPackages.clr.icd
        rocmPackages.clr
      ];
    };

    networking.firewall = {
      # Stardew Valley and Satisfactory
      allowedTCPPorts = [
        24642 # Stardew Valley
        7777 # Satisfactory
        8888 # Satisfactory
      ];

      allowedUDPPorts = [
        24642 # Stardew Valley Discovery/Data
        27036 # Steam Remote Play
        7777 # Satisfactory
        8888 # Satisfactory
        19132 # Minecraft Bedrock LAN (IPv4)
        19133 # Minecraft Bedrock LAN (IPv6)
      ];

      # Steamworks P2P and Voice Chat ranges
      allowedUDPPortRanges = [
        {
          from = 27000;
          to = 27031;
        }
        {
          from = 4380;
          to = 4380;
        }
      ];
    };

    environment.systemPackages = with pkgs; [
      protonup-qt
      faudio
      xwayland-satellite
      protontricks
      steam-run
      dotnet-sdk_8
      icu
      zlib
      openssl
      prelink
    ];
  }
