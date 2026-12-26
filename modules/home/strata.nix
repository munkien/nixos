{
  pkgs,
  lib,
  osConfig,
  ...
}: let
  strata = import ../../packages/strata.nix {inherit pkgs;};
in
  lib.mkIf osConfig.my.user.strata.enable {
    home.packages = [
      strata.strataTerminal
      strata.strataDesktop
    ];

    xdg.desktopEntries = {
      strata = {
        name = "Strata";
        genericName = "Local AI";
        comment = "Local AI models with a chat and coding workspace";
        exec = "${strata.strataDesktop}/bin/strata-desktop %U";
        icon = strata.strataDesktopIcon;
        categories = ["Development" "Utility"];
        terminal = false;
        startupNotify = true;
      };
    };
  }
