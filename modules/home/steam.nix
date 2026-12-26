{
  lib,
  pkgs,
  osConfig,
  ...
}: let
  launchOptions = osConfig.my.gaming.steamLaunchOptions;
  optionsJson = pkgs.writeText "steam-launch-options.json" (builtins.toJSON launchOptions);
  applyLaunchOptions = pkgs.writeShellScript "steam-launch-options" ''
    exec ${pkgs.perl}/bin/perl ${./steam-launch-options.pl} ${optionsJson}
  '';
in
  lib.mkIf (osConfig.my.gaming.enable && launchOptions != {}) {
    # Steam stores per-game launch options in mutable userdata localconfig.vdf
    # files. Apply the declarative values during activation so a rebuild fixes
    # the file even if Steam is not launched afterwards.
    home.activation.steamLaunchOptions = lib.hm.dag.entryAfter ["writeBoundary"] ''
      run ${applyLaunchOptions}
    '';

    # Steam can overwrite localconfig.vdf from memory when it exits (for
    # example if a deploy patches it while a game session is running), so also
    # apply it right before Steam starts. This shadows the system `steam` on
    # PATH; the NixOS package stays at /run/current-system/sw/bin/steam.
    home.packages = [
      (pkgs.writeShellScriptBin "steam" ''
        ${applyLaunchOptions} || true
        exec ${osConfig.programs.steam.package}/bin/steam "$@"
      '')
    ];
  }
