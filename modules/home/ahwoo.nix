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

    # Upstream writes its own hidden x-scheme-handler entry to
    # ~/.local/share/applications/ahwoo.desktop at launch, which shadows a
    # Home Manager entry with the same name. Use a distinct ID for the
    # visible launcher and route the URI scheme to it as well.
    xdg.desktopEntries = {
      ahwoo-client = {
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
      "x-scheme-handler/ahwoo" = "ahwoo-client.desktop";
    };
  }
