{lib, ...}: {
  # Shared fleet vocabulary: what a host *is*, not how to build one.
  #
  # These options are declared in one module because they are cross-cutting: a
  # single host sets them and NixOS modules, Home Manager modules, the health
  # gate and the assertion suite all read them. They were previously spread over
  # modules/nixos/options.nix and modules/home/options.nix purely by which
  # subsystem consumed them, which meant one host's profile was described in two
  # files that had to agree.
  options.my = {
    role = lib.mkOption {
      type = lib.types.enum ["server" "desktop" "kiosk"];
      default = "server";
      description = ''
        What this machine is for. Selects which invariant group applies in
        flake-parts/tests.nix. This is not a feature flag: it enables nothing,
        it only decides which assertions are meaningful for the host.

        Declared rather than inferred from `my.desktop.enable` on purpose.
        Inferring would mean a host whose desktop module failed to import
        silently got a weaker invariant set, and the suite would pass because
        the thing it was checking had disappeared.
      '';
    };

    desktop.enable = lib.mkEnableOption "Whether this system is a desktop/graphical interface or not. Affects various desktop-related configurations.";

    gaming = {
      enable = lib.mkEnableOption "Whether this system is used for gaming. Affects various gaming-related configurations.";

      steamLaunchOptions = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {};
        example = {"648800" = "gamemoderun %command%";};
        description = ''
          Per-app Steam launch options keyed by Steam App ID. Written to each
          Home Manager user's Steam `localconfig.vdf` files on activation and
          before Steam starts by `modules/home/steam.nix`.
        '';
      };
    };

    containers.user = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "munkien";
      description = ''
        User to add to the "podman" and "docker" groups so they can manage
        containers. Defaults to null because a host may have no interactive user
        at all (e.g. a kiosk).
      '';
    };

    # User-scoped, but declared here so the whole profile is one surface and the
    # assertion suite can read it without importing the Home Manager module.
    user = {
      developer.enable = lib.mkEnableOption "Enable various developer tools";

      imageGeneration.enable = lib.mkEnableOption "ComfyUI Desktop with the Pony Diffusion V6 XL checkpoint";

      strata.enable = lib.mkEnableOption "Strata local AI desktop app and Terminal";

      ahwoo.enable = lib.mkEnableOption "Ahwoo desktop client";

      paseo = lib.mkOption {
        type = lib.types.submodule {
          options = {
            enable = lib.mkEnableOption "Run the Paseo daemon in the user's login session";

            listen = lib.mkOption {
              type = lib.types.str;
              default = "127.0.0.1:6767";
              example = "0.0.0.0:6767";
              description = "Address and port the Paseo daemon listens on (PASEO_LISTEN).";
            };

            hostnames = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [];
              example = ["paseo.example.com" ".lan"];
              description = "Extra Host header names accepted by the Paseo daemon (PASEO_HOSTNAMES). IPs and localhost are always accepted.";
            };
          };
        };
        default = {};
      };

      autostart = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Applications to start with the graphical session.";
      };
    };

    # SSH key auto-loading configuration
    sshKeyAutoLoad = lib.mkOption {
      type = lib.types.submodule {
        options = {
          enable = lib.mkEnableOption "automatically load SSH keys on login";

          keys = lib.mkOption {
            type = lib.types.str;
            default = "";
            description = "Space-separated list of paths to SSH private key files";
          };
        };
      };
      default = {
        enable = false;
        keys = "";
      };
      example = {
        enable = true;
        keys = "/home/munkien/.ssh/id_ed25519 /home/munkien/.ssh/github";
      };
    };
  };
}
