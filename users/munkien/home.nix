{
  pkgs,
  lib,
  inputs,
  osConfig,
  lutris,
  ...
}: {
  imports = [
    (inputs.import-tree ../../modules/home)
  ];

  home = {
    username = "munkien";
    homeDirectory = "/home/munkien";
    stateVersion = "26.05";

    packages = with pkgs;
      lib.optionals osConfig.my.desktop.enable [
        kdePackages.kio-extras
        headsetcontrol
        winbox4
        keepassxc
        woeusb-ng
        moonlight-qt
        rustdesk
        localsend
        signal-desktop
        obsidian
        zenmap
        variety
        proton-pass
        protonmail-desktop
        proton-vpn
        rclone
        libreoffice-qt-stable
        tor-browser
        wezterm
        arp-scan

        qemu
        virt-manager

        kdePackages.kate
        vscodium

        # AI
        unsloth-desktop
        claude-code

        # Midtfyns
        google-chrome

        # Gaming
        heroic
        satisfactorymodmanager
        liquidwar
        tbe
      ]
      ++ [
        bat
        eza
      ];
  };

  programs = {
    home-manager.enable = true;

    # The package comes from the gtk2-free override in
    # modules/nixos/gaming.nix, forwarded through extraSpecialArgs in
    # modules/nixos/home-manager.nix. Home Manager's default (`pkgs.lutris`)
    # does not evaluate.
    lutris = lib.mkIf osConfig.my.gaming.enable {
      enable = true;
      package = lutris;
    };

    git = {
      enable = true;

      signing = {
        key = "~/.ssh/id_ed25519.pub";
        format = "ssh";
        signByDefault = true;
      };

      settings = {
        user = {
          name = "munkien";
          email = "munkien@gmail.com";
        };
        init.defaultBranch = "master";
        pull.rebase = true;
        core.editor = "nano";
        push.autoSetupRemote = true;
        url."git@github.com:".insteadOf = "https://github.com/";
        safe.directory = [
          "/home/munkien/nixos"
        ];
      };
    };
  };

  systemd.user.tmpfiles.rules = [
    "X %h/.cache/nix - - - -"
    "e %h/.cache - - - 7d -"
  ];

  programs.plasma.workspace = lib.mkIf osConfig.my.desktop.enable {
    lookAndFeel = "breeze-dark";
    wallpaper = ./default-wallpaper.jpg;
  };

  services.flatpak.packages = lib.mkIf osConfig.my.desktop.enable [
    "net.openra.OpenRA"
    "com.play0ad.zeroad"
    "com.remnantsoftheprecursors.ROTP"
    "info.beyondallreason.bar"
    "com.revolutionarygamesstudio.ThriveLauncher"
  ];

  xdg = lib.mkIf osConfig.my.desktop.enable {
    portal = {
      enable = true;
      extraPortals = [pkgs.kdePackages.xdg-desktop-portal-kde];
      config.common.default = "kde";
    };

    mimeApps = {
      enable = true;
      defaultApplications = {
        "text/html" = "firefox.desktop";
        "x-scheme-handler/http" = "firefox.desktop";
        "x-scheme-handler/https" = "firefox.desktop";
        "x-scheme-handler/about" = "firefox.desktop";
        "x-scheme-handler/unknown" = "firefox.desktop";
      };
    };
    configFile = {
      "mimeapps.list".force = true;
      "logid.cfg".text = ''
        devices: (
          {
            name: "MX Master 3S";
            smartshift: { on: true; threshold: 20; };
            hiresscroll: { hires: true; invert: false; target: false; };
            dpi: 1500;

            buttons: (
              {
                cid: 0xc3;
                action: {
                  type: "Gestures";
                  gestures: (
                    { direction: "Up"; mode: "OnRelease"; action: { type: "Keypress"; keys: ["KEY_PLAYPAUSE"]; }; },
                    { direction: "Down"; mode: "OnRelease"; action: { type: "Keypress"; keys: ["KEY_MUTE"]; }; }
                  );
                };
              }
            );
          }
        );
      '';
    };
  };
}
