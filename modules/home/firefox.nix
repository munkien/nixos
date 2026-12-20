{
  pkgs,
  config,
  lib,
  osConfig,
  ...
}: let
  # Force-install an extension from AMO by its slug.
  amo = slug: {
    install_url = "https://addons.mozilla.org/firefox/downloads/latest/${slug}/latest.xpi";
    installation_mode = "force_installed";
  };

  # Prefs shared by every profile.
  commonSettings = {
    "extensions.activeThemeID" = "firefox-compact-dark@mozilla.org";
    "widget.use-xdg-desktop-portal.file-picker" = 1;
    # Allow ext+container bookmark URLs without Firefox's external-protocol prompt.
    "network.protocol-handler.external.ext+container" = true;

    # Keep memory use in check: unload background tabs under pressure, cap the
    # number of content processes, and limit in-memory cache and closed-tab
    # history (defaults are 8, auto-sized, and 25 respectively).
    "browser.tabs.unloadOnLowMemory" = true;
    "dom.ipc.processCount" = 4;
    "browser.cache.memory.capacity" = 131072; # 128 MB
    "browser.sessionstore.max_tabs_undo" = 5;

    # Let one Firefox host isolated login/session "containers" (cookie jars,
    # localStorage, IndexedDB) instead of needing a separate profile per site.
    "privacy.userContext.enabled" = true;
    "privacy.userContext.ui.enabled" = true;
  };

  # Upstream "Open Bookmarks in Tabgroup" only accepts http(s) bookmarks.
  # Patch it to understand ext+container: URLs so a folder of container
  # bookmarks opens as a tab group in the right containers.
  openBookmarksTabgroup = pkgs.stdenvNoCC.mkDerivation {
    pname = "firefox-open-bookmarks-in-tabgroup";
    version = "1.3.1+munkien.1";

    src = pkgs.fetchFromGitHub {
      owner = "igorlogius";
      repo = "webextensions";
      rev = "d595e6ff83bba70348f04e5199ab0105d09ac564";
      hash = "sha256-9fKiM70y8I9bdlVlXXR4dx2LlROx6BC3WmioeBt7ppg=";
    };

    nativeBuildInputs = [pkgs.zip];

    postPatch = ''
      cp ${./firefox-extensions/open-bookmarks-in-tabgroup/background.js} sources/open-bookmarks-in-tabgroup/background.js
      cp ${./firefox-extensions/open-bookmarks-in-tabgroup/manifest.json} sources/open-bookmarks-in-tabgroup/manifest.json
    '';

    buildPhase = ''
      runHook preBuild
      mkdir -p "$out/share/mozilla/extensions/{ec8030f7-c20a-464f-9b0e-13a3a9e97384}"
      (cd sources/open-bookmarks-in-tabgroup && zip -qr "$out/share/mozilla/extensions/{ec8030f7-c20a-464f-9b0e-13a3a9e97384}/{09c2ee9a-e0e2-4e58-bd16-3905fbb3cdf8}.xpi" .)
      runHook postBuild
    '';

    dontInstall = true;
    dontFixup = true;
    passthru.addonId = "{09c2ee9a-e0e2-4e58-bd16-3905fbb3cdf8}";
  };

  # Bookmark helper: bm "Name" "https://..." [ "tag" ]
  bm = name: url: tags: {inherit name url tags;};

  # Bookmark helper that opens the URL in a named container, regardless of
  # which container the current tab is in.
  bmc = container: name: url: tags: {
    inherit name tags;
    url = "ext+container:name=${lib.escapeURL container}&url=${lib.escapeURL url}";
  };

  # Desktop launcher for a given profile name.
  mkLauncher = profile: genericName: {
    name = "Firefox — ${profile}";
    inherit genericName;
    exec = ''firefox -P "${profile}" -no-remote %U'';
    icon = "firefox";
    terminal = false;
    categories = ["Network" "WebBrowser"];
  };
in
  lib.mkIf osConfig.my.desktop.enable {
    home.packages = [pkgs.pywalfox-native];

    programs.firefox = {
      enable = lib.mkDefault true;
      configPath = "${config.xdg.configHome}/mozilla/firefox";

      nativeMessagingHosts = [pkgs.kdePackages.plasma-browser-integration];

      globalExtensions = [openBookmarksTabgroup];

      policies = {
        DisplayBookmarksToolbar = "always";
        DisableMasterPasswordCreation = true;
        PasswordManagerEnabled = false;
        SkipTermsOfUse = true;
        ShowHomeButton = true;
        DisableProfileImport = true;
        DisableTelemetry = true;
        DefaultDownloadDirectory = "/scratch/download";

        ExtensionSettings = {
          "plasma-browser-integration@kde.org" = amo "plasma-integration";
          "sponsorBlocker@ajay.app" = amo "sponsorblock";
          "dearrow@ajay.app" = amo "dearrow";
          "78272b6fa58f4a1abaac99321d503a20@proton.me" = amo "proton-pass";
          "vpn@proton.ch" = amo "proton-vpn-firefox-extension";
          "firefox-extension@steamdb.info" = amo "steam-database";
          "uBlock0@raymondhill.net" = amo "ublock-origin";
          "@testpilot-containers" = amo "multi-account-containers";
          "{f069aec0-43c5-4bbf-b6b4-df95c4326b98}" = amo "open-url-in-container";
        };
      };

      profiles = {
        Home = {
          id = 0;
          name = "Home";
          path = "munkien";
          isDefault = true;
          settings = commonSettings;

          search = {
            force = true;
            default = "ddg";

            engines = {
              "Nix Packages" = {
                urls = [{template = "https://search.nixos.org/packages?query={searchTerms}";}];
                icon = "https://nixos.org/favicon.png";
                updateInterval = 24 * 60 * 60 * 1000;
                definedAliases = ["@np"];
              };

              "GitHub" = {
                urls = [{template = "https://github.com/search?q={searchTerms}&type=repositories";}];
                definedAliases = ["@gh"];
              };

              "google".metaData.hidden = true;
            };
          };

          bookmarks = {
            force = true;
            settings = [
              {
                name = "Bookmarks Toolbar";
                toolbar = true;
                bookmarks = [
                  (bm "Gemini" "https://gemini.google.com/" [])
                  (bm "ChatGPT" "https://chatgpt.com/" [])
                  (bm "Actual Budget" "https://vehement-jaguar.pikapod.net/budget" [])
                  (bm "Stardew Valley Expanded Wiki" "https://stardewvalleyexpanded.wiki.gg/" ["gaming" "wiki"])
                  (bm "Paseo Tasks" "https://app.paseo.sh/h/srv_nkODiCmliYW9/plugin/better-paseo/surface/tasks" [])
                  {
                    name = "Streaming";
                    bookmarks = [
                      (bm "YouTube" "https://youtube.com/" ["entertainment"])
                      (bm "HBO" "https://hbomax.com/" ["entertainment"])
                      (bm "Netflix" "https://netflix.com/" ["entertainment"])
                      (bm "TV2 Play" "https://play.tv2.dk/" ["entertainment"])
                    ];
                  }
                  {
                    name = "NixOS";
                    bookmarks = [
                      (bm "NixOS Search" "https://search.nixos.org/packages" ["nix" "dev"])
                      (bm "NixOS Plasma Manager Search" "https://nix-community.github.io/plasma-manager/options.xhtml" ["nix" "dev"])
                      (bm "NixOS Home Manager Search" "https://home-manager-options.extranix.com/" ["nix" "dev"])
                      (bm "NixOS Noogle Search" "https://noogle.dev/" ["nix" "dev"])
                    ];
                  }
                  {
                    name = "Midtfyns Festival";
                    bookmarks = [
                      (bmc "Midtfyns Festival" "Asana" "https://app.asana.com/" ["work"])
                      (bmc "Midtfyns Festival" "Outlook" "https://outlook.office.com/mail/" ["work"])
                      (bmc "Midtfyns Festival" "Teams" "https://teams.microsoft.com/" ["work"])
                      (bmc "Midtfyns Festival" "MailTrap" "https://mailtrap.io/sandboxes/4555739/settings" ["dev"])
                      (bmc "Midtfyns Festival" "Claude" "https://claude.ai/" ["dev"])
                      (bmc "Midtfyns Festival" "Front" "https://mf-bagland-staging.azurewebsites.net/" ["dev"])
                      (bmc "Midtfyns Festival" "Admin" "https://mf-bagland-staging.azurewebsites.net/admin" ["dev"])
                      (bmc "Midtfyns Festival" "GitHub Repo" "https://github.com/Midtfyns-festival/Bagland" ["dev" "github"])
                    ];
                  }
                ];
              }
            ];
          };
        };

        Work = {
          id = 1;
          name = "Work";
          path = "work";
          settings = commonSettings;
        };

        Midtfyns = {
          id = 2;
          name = "Midtfyns Festival";
          path = "midtfyns";
          settings = commonSettings;

          bookmarks = {
            force = true;
            settings = [
              {
                name = "Workspace";
                toolbar = true;
                bookmarks = [
                  (bmc "Midtfyns Festival" "Asana" "https://app.asana.com/" ["work"])
                  (bmc "Midtfyns Festival" "Outlook" "https://outlook.office.com/mail/" ["work"])
                  (bmc "Midtfyns Festival" "Teams" "https://teams.microsoft.com/" ["work"])
                ];
              }
              {
                name = "Development";
                toolbar = true;
                bookmarks = [
                  (bmc "Midtfyns Festival" "MailTrap" "https://mailtrap.io/sandboxes/4555739/settings" ["dev"])
                  (bmc "Midtfyns Festival" "Claude" "https://claude.ai/" ["dev"])
                ];
              }
              {
                name = "Sandbox Bagland";
                toolbar = true;
                bookmarks = [
                  (bmc "Midtfyns Festival" "Front" "https://mf-bagland-staging.azurewebsites.net/" ["dev"])
                  (bmc "Midtfyns Festival" "Admin" "https://mf-bagland-staging.azurewebsites.net/admin" ["dev"])
                  (bmc "Midtfyns Festival" "GitHub Repo" "https://github.com/Midtfyns-festival/Bagland" ["dev" "github"])
                ];
              }
            ];
          };
        };

        H = {
          id = 3;
          name = "H";
          path = "h";
          settings = commonSettings;
        };
      };
    };

    xdg.desktopEntries = {
      firefox-work = mkLauncher "Work" "Work Browser";
      firefox-midtfyns = mkLauncher "Midtfyns Festival" "Midtfyns Browser";
      firefox-h = mkLauncher "H" "H Browser";

      firefox-profile-manager = {
        name = "Firefox — Profile Manager";
        genericName = "Manage Firefox Profiles";
        exec = "firefox -P";
        icon = "firefox";
        terminal = false;
        categories = ["Network" "WebBrowser"];
      };
    };
  }
