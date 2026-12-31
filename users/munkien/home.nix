{
  config,
  pkgs,
  lib,
  inputs,
  osConfig,
  lutris,
  ...
}: {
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
        # Minecraft Bedrock (Windows/GDK edition) via WineGDK, using the
        # Microsoft Store licence. Owns its own desktop entry.
        inputs.bedrock-on-linux.packages.${pkgs.stdenv.hostPlatform.system}.default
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
        # Headless hosts cannot unlock the passphrase-protected owner key at
        # login, so their commits use the no-passphrase AI signing key instead.
        # Its public half is in keys/allowed_signers and the private half is
        # copied to the host manually (docs/manual-steps.md, section 12).
        key =
          if osConfig.my.desktop.enable
          then "~/.ssh/id_ed25519.pub"
          else "~/.ssh/id_ed25519_ai_signing.pub";
        format = "ssh";
        signByDefault = true;
      };

      settings = lib.mkMerge [
        {
          user = {
            name = "munkien";
            email = "munkien@gmail.com";
          };
          init.defaultBranch = "master";
          pull.rebase = true;
          core.editor = "nano";
          push.autoSetupRemote = true;
          safe.directory = [
            "/home/munkien/nixos"
          ];
          # Lets `git log --show-signature` verify both the owner and AI keys;
          # the file is the same allowlist comin uses for deployments.
          gpg.ssh.allowedSignersFile = "${config.home.homeDirectory}/.config/git/allowed_signers";
          # Scheduled maintenance needs an explicit task schedule. Without a
          # strategy, `git maintenance run --schedule=<freq>` does nothing.
          maintenance.strategy = "incremental";
        }
        # The desktop unlocks the owner SSH key in its agent, so GitHub over
        # SSH is convenient there. A headless host has no passphrase prompt;
        # use the `gh` token over HTTPS instead, so agents can clone and push
        # without an unlocked SSH key.
        (lib.mkIf osConfig.my.desktop.enable {
          url."git@github.com:".insteadOf = "https://github.com/";
        })
        (lib.mkIf (!osConfig.my.desktop.enable) {
          credential."https://github.com".helper = "!gh auth git-credential";
        })
      ];

      # Home Manager writes maintenance.repo into the read-only global git
      # config and installs the hourly/daily/weekly systemd user timers, which
      # is the declarative equivalent of `git maintenance start`.
      maintenance = {
        enable = true;
        repositories = [
          "${config.home.homeDirectory}/nixos"
          "${config.home.homeDirectory}/mentorapp"
          "${config.home.homeDirectory}/Documents/bitburner4"
          "${config.home.homeDirectory}/munkitauto"
          "${config.home.homeDirectory}/munkitbrain"
        ];
      };
    };
  };

  systemd.user = {
    tmpfiles.rules = [
      "X %h/.cache/nix - - - -"
      "e %h/.cache - - - 7d -"
    ];

    # Local issue-stage sync for munkitbrain on the headless server. State
    # lives under ~/.local/state outside the repo (created by StateDirectory),
    # and the service uses gh's existing login rather than storing a token in
    # the unit.
    services.munkitbrain-issue-stage = lib.mkIf (osConfig.networking.hostName == "server-home-1") {
      Unit.Description = "Sync GitHub issue and PR labels (munkitbrain)";
      Service = {
        Type = "oneshot";
        WorkingDirectory = "${config.home.homeDirectory}/munkitbrain";
        Environment = [
          "PATH=/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin:/usr/bin:/bin"
        ];
        ExecStart = "/etc/profiles/per-user/${config.home.username}/bin/node scripts/issue-stage.mjs";
        StateDirectory = "munkitbrain";
        StateDirectoryMode = "0700";
      };
    };

    timers.munkitbrain-issue-stage = lib.mkIf (osConfig.networking.hostName == "server-home-1") {
      Unit.Description = "Run munkitbrain issue-stage hourly";
      Timer = {
        OnBootSec = "1min";
        OnUnitActiveSec = "1h";
        Unit = "munkitbrain-issue-stage.service";
      };
      Install.WantedBy = ["timers.target"];
    };
  };

  programs.plasma.workspace = lib.mkIf osConfig.my.desktop.enable {
    lookAndFeel = "breeze-dark";
    # Not `./default-wallpaper.jpg` directly: that resolves to a path inside the
    # flake's own store copy, which changes with every commit and is then
    # garbage-collected by nh-clean, leaving Plasma pointing at a missing file
    # ("unknown wallpaper provider type", default wallpaper shown).
    wallpaper = "${config.home.homeDirectory}/.local/share/wallpapers/default-wallpaper.jpg";
  };

  home.file.".local/share/wallpapers/default-wallpaper.jpg" = lib.mkIf osConfig.my.desktop.enable {
    source = ./default-wallpaper.jpg;
  };

  home.file.".config/git/allowed_signers".source = ../../keys/allowed_signers;

  services.flatpak.packages = lib.mkIf osConfig.my.desktop.enable [
    # Games
    "net.openra.OpenRA"
    "com.play0ad.zeroad"
    "com.remnantsoftheprecursors.ROTP"
    "info.beyondallreason.bar"
    "com.revolutionarygamesstudio.ThriveLauncher"
    "com.endlessnetwork.frogsquash"
    # Apps (installed by hand until 2026-12-13, now declared)
    "com.daniel15.wcc"
    "com.github.tchx84.Flatseal"
    "com.google.Chrome"
    "com.rafaelmardojai.Blanket"
    "io.github.ilya_zlobintsev.LACT"
    "io.github.pwr_solaar.solaar"
    "org.gimp.GIMP"
    "org.kde.kalm"
    "org.upnproutercontrol.UPnPRouterControl"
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
        "text/html" = "firefox-devedition.desktop";
        "x-scheme-handler/http" = "firefox-devedition.desktop";
        "x-scheme-handler/https" = "firefox-devedition.desktop";
        "x-scheme-handler/about" = "firefox-devedition.desktop";
        "x-scheme-handler/unknown" = "firefox-devedition.desktop";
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
