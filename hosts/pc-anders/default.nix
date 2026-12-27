{
  pkgs,
  lib,
  ...
}: {
  imports = [
    ../../users/munkien

    ./filesystem.nix
    ./wifi.nix

    ./ollama.nix
    ./nixi.nix
    ./ci-runner.nix
  ];

  system.stateVersion = "26.11";

  my = {
    role = "desktop";
    desktop.enable = true;
    gaming = {
      enable = true;

      # Raft collapses to ~27 FPS on the Radeon under Proton without GameMode,
      # even at lowest graphics settings. This is the launch option that fixed
      # it, kept declarative in modules/home/steam.nix.
      steamLaunchOptions = {
        "648800" = "PROTON_ENABLE_WAYLAND=1 gamemoderun %command%";
      };
    };
    flakeDir = "/home/munkien/nixos";

    user = {
      # Start the Paseo daemon with the login session instead of launching
      # `nix run github:getpaseo/paseo` by hand. The service is defined in
      # modules/home/paseo.nix; the package is pinned as a flake input.
      paseo.enable = true;

      # ComfyUI Desktop using the ROCm-built PyTorch and the Pony Diffusion V6 XL
      # checkpoint. See modules/home/image-generation.nix.
      imageGeneration.enable = true;

      # Strata local AI app + Terminal (LLM inference on the Radeon GPU via HIP;
      # also the CLI used for `strata connect`). See modules/home/strata.nix.
      strata.enable = true;

      # Ahwoo games client. See modules/home/ahwoo.nix.
      ahwoo.enable = true;
    };

    # Torrent traffic only. The tunnel installs no default route (table = "off")
    # and traffic is steered by uid, so Tailscale and normal desktop traffic are
    # unaffected. See modules/nixos/proton-vpn.nix.
    protonVpn = {
      enable = true;
      endpoint = "45.83.126.1:51820";
      downloadDir = "/home/munkien/Downloads/torrents";
      downloadOwner = "munkien";

      # The server's public key, not a credential: it is the peer this host
      # authenticates to, and it is meaningless without the private key that
      # lives encrypted in secrets/services/proton-wg.age. ripsecrets matches on
      # the base64 shape and cannot tell the two apart, hence the allowlist.
      peerPublicKey = "JMGP8LdMl8N5Q8lXt25cPpvMcWvzoVjP/bAZ+88LUCM="; # pragma: allowlist secret
    };

    # Prompt for the key passphrase at Plasma login (ksshaskpass), then re-add
    # it every 12h so it never expires mid-session. Without this the hardware
    # key never got loaded here.
    sshKeyAutoLoad = {
      enable = true;
      keys = "~/.ssh/id_ed25519";
    };
  };

  services.comin.enable = true;

  # Claude Desktop runs the app in an embedded VM (Cowork) and keeps the login
  # session alive over vsock, so it needs KVM access and the vhost_vsock device
  # in addition to libvirt. The munkien user is in the "kvm" group via
  # users/munkien/default.nix.
  virtualisation.docker.enable = true;
  virtualisation.libvirtd.enable = true;

  # Needed by Claude Desktop's Cowork VM; kept off the shared user profile so
  # the server does not grant it.
  users.users.munkien.extraGroups = ["kvm"];

  # Both keep their state under /var/lib, which is the 4G tmpfs root here:
  # pulled images and VM definitions disappeared on every reboot, and one large
  # `docker pull` could fill `/` and take the session down with it.
  preservation.preserveAt."/persist".directories = [
    "/var/lib/docker"
    "/var/lib/libvirt"
  ];
  boot.kernelModules = ["kvm-amd" "vhost_vsock"]; # pc-anders has a Ryzen (amdgpu) iGPU

  hardware = {
    facter = {
      enable = true;
      reportPath = ./facter.json;
    };
    graphics = {
      enable = true;
      enable32Bit = true;
      # ROCm OpenCL for the AMD iGPU: a fact about this machine, so it lives
      # here rather than in the fleet-wide gaming module.
      extraPackages = with pkgs; [
        rocmPackages.clr.icd
        rocmPackages.clr
      ];
    };
    bluetooth = {
      enable = true;
      powerOnBoot = true;
      settings = {
        General = {
          Enable = "Source,Sink,Media,Socket";
        };
      };
    };
    logitech.wireless.enable = true;
  };

  # Replaces the removed `hardware.logitech.wireless.enableGraphical`. Note that
  # programs.solaar.enable only ships the package: autostart requires
  # userService.enable, which is off by default. This preserves the previous
  # behaviour of starting Solaar at login.
  programs.solaar = {
    enable = true;
    userService.enable = true;
  };

  # networking.hostName is set by flake-parts/hosts.nix from the directory name.
  age.rekey.hostPubkey = lib.strings.trim (builtins.readFile ./hostPubkey.pub);

  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = "radeonsi";
  };

  services = {
    xserver.videoDrivers = ["amdgpu"];

    pipewire.wireplumber.extraConfig."10-strict-audio-blacklist" = {
      "monitor.alsa.rules" = [
        {
          matches = [
            # Disables GPU HDMI/DP audio (Navi) and Motherboard audio (Starship)
            {"node.name" = "~alsa_output.pci.*";}
            # Disables the AB13X and generic CS202 USB adapters
            {"node.name" = "~alsa_output.usb-Generic.*";}
            {"node.name" = "~alsa_output.usb-AB13X.*";}
          ];
          actions = {
            update-props = {
              "node.disabled" = true;
            };
          };
        }
      ];
    };

    blueman.enable = true;
  };

  boot = {
    supportedFilesystems = ["bcachefs" "btrfs"];
    kernelPackages = pkgs.linuxPackages_latest;

    initrd = {
      availableKernelModules = ["nvme" "ahci" "xhci_pci" "usb_storage" "usbhid" "sd_mod"];
      supportedFilesystems = ["bcachefs" "btrfs"];
      kernelModules = ["amdgpu"];
    };

    plymouth = {
      enable = true;
      themePackages = [pkgs.plymouth-matrix-theme];
    };

    kernelParams = [
      "nvme.max_host_mem_size_mb=64"
      "pcie_aspm=off"
      "usbcore.autosuspend=-1"
      "snd_hda_intel.power_save=0"
      "snd_hda_intel.power_save_controller=N"
    ];

    kernel.sysctl = {
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
    };

    # Cap RAM-backed /tmp (the fleet default is 50% of RAM, 16G here).
    tmp.tmpfsSize = lib.mkForce "8G";
  };
}
