{
  pkgs,
  inputs,
  lib,
  osConfig,
  config,
  ...
}: let
  generation = import ../../packages/image-generation.nix {
    inherit pkgs inputs;
  };

  home = config.home.homeDirectory;
  comfyInstall = "${home}/ComfyUI-Installs/NixComfyUI";
  comfyModel = "ponyDiffusionV6XL_v6StartWithThisOne.safetensors";

  # Seed ComfyUI Desktop with a single "git clone" installation backed by the
  # Nix-built ComfyUI environment. Desktop's git source just needs
  # <installPath>/ComfyUI/main.py and <venvPath>/bin/python3, so both are
  # symlinks into the store and no runtime pip install is required. Desktop
  # rewrites installations.json on startup (it also seeds its Cloud entry), so
  # force=true relinks our record on every switch, like Firefox profiles.ini.
  desktopInstallations = [
    {
      id = "inst-nix-comfyui";
      name = "ComfyUI (Nix + Pony V6 XL)";
      createdAt = "2026-12-23T00:00:00.000Z";
      installPath = comfyInstall;
      sourceId = "git";
      sourceLabel = "Git clone";
      venvPath = "${comfyInstall}/venv";
      status = "installed";
      installedOnce = true;
      seen = true;
      version = generation.comfyuiBackend.version or "nix";
      # Run VAE decoding on the CPU: the ROCm VAE path is the unstable part of
      # this setup, while --cpu-vae is deterministic and supported upstream.
      launchArgs = "--disable-auto-launch --cpu-vae";
      launchMode = "window";
      browserPartition = "shared";
      useSharedModels = true;
      useSharedInput = true;
      useSharedOutput = true;
    }
  ];
in
  lib.mkIf osConfig.my.user.imageGeneration.enable {
    home.packages = [
      generation.comfyuiDesktop
      generation.forgeWebui
    ];

    home.file = {
      # ComfyUI Desktop managed installation layout. The backend is read-only
      # in the store; ComfyUI's nixpkgs patch keeps mutable user data under
      # $XDG_DATA_HOME/comfyui and Desktop passes shared input/output/model
      # paths from $HOME/ComfyUI-Shared.
      "ComfyUI-Installs/NixComfyUI/ComfyUI".source = "${generation.comfyuiBackend}/share/comfyui";
      "ComfyUI-Installs/NixComfyUI/venv/bin/python3".source = "${generation.comfyDesktopPython}/bin/comfyui-desktop-python";
      "ComfyUI-Installs/NixComfyUI/venv/pyvenv.cfg".text = ''
        home = ${generation.comfyDesktopPython}
        include-system-site-packages = false
      '';

      ".local/share/comfyui-desktop-2/installations.json" = {
        force = true;
        text = builtins.toJSON desktopInstallations;
      };

      # Pinned Desktop build; don't let its ToDesktop updater try to replace
      # the read-only AppImage in /nix/store.
      ".config/comfyui-desktop-2/settings.json" = {
        force = true;
        text = builtins.toJSON {
          autoInstallUpdates = false;
          autoUpdate = false;
        };
      };

      # Both UIs read the same store copy of Pony Diffusion V6 XL.
      "ComfyUI-Shared/models/checkpoints/${comfyModel}".source = generation.ponyDiffusionV6XL;
      ".local/share/stable-diffusion-webui-forge/models/Stable-diffusion/${comfyModel}".source = generation.ponyDiffusionV6XL;
    };

    xdg.desktopEntries = {
      comfyui-desktop = {
        name = "ComfyUI Desktop";
        genericName = "Diffusion model GUI";
        comment = "ComfyUI Desktop with the Nix ROCm backend and Pony Diffusion V6 XL";
        exec = "${generation.comfyuiDesktop}/bin/comfyui-desktop %U";
        icon = generation.comfyDesktopIcon;
        categories = ["Graphics" "3DGraphics"];
        terminal = false;
        startupNotify = true;
      };

      forge-webui = {
        name = "Forge WebUI";
        genericName = "Diffusion model GUI";
        comment = "Stable Diffusion WebUI Forge (ROCm) with Pony Diffusion V6 XL";
        exec = "${generation.forgeWebui}/bin/forge-webui --autolaunch";
        categories = ["Graphics" "3DGraphics"];
        terminal = true;
      };
    };
  }
