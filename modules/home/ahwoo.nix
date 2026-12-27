{
  pkgs,
  lib,
  osConfig,
  ...
}: let
  ahwoo = import ../../packages/ahwoo.nix {inherit pkgs;};
in
  lib.mkIf osConfig.my.user.ahwoo.enable {
    home.packages = [ahwoo.ahwoo];

    xdg.desktopEntries = {
      ahwoo = {
        name = "Ahwoo";
        genericName = "Game launcher";
        comment = "Install, launch and update games from your Ahwoo library";
        exec = "${ahwoo.ahwoo}/bin/ahwoo %u";
        icon = ahwoo.ahwooIcon;
        categories = ["Game"];
        mimeType = ["x-scheme-handler/ahwoo"];
        terminal = false;
        startupNotify = true;
      };
    };

    xdg.mimeApps.defaultApplications = {
      "x-scheme-handler/ahwoo" = "ahwoo.desktop";
    };
  }
