{pkgs, ...}: let
  bootUuid = "C1A0-38E8";
  sysUuid = "69147e59-47cc-40a0-8f7d-6da287866591";
  bcachefs_device = "/dev/disk/by-uuid/${sysUuid}";
in {
  environment.systemPackages = with pkgs; [
    bcachefs-tools
  ];

  boot = {
    supportedFilesystems = ["bcachefs"];
    initrd.supportedFilesystems = ["bcachefs"];
  };

  # Compressed RAM swap, sized like pc-anders so memory pressure pages out cold
  # data instead of stalling.
  zramSwap = {
    enable = true;
    memoryPercent = 100;
    priority = 100;
  };

  fileSystems = {
    # BOOT (EFI)
    "/boot" = {
      device = "/dev/disk/by-uuid/${bootUuid}";
      fsType = "vfat";
      options = ["fmask=0077" "dmask=0077"];
      neededForBoot = true;
    };

    # BCACHEFS MASTER MOUNT (Pool)
    # Vi mounter selve partitionen ét sted først.
    "/mnt/bcachefs" = {
      device = bcachefs_device;
      fsType = "bcachefs";
      options = [
        "defaults"
        "noatime"
        "discard"
      ];
      neededForBoot = true;
    };

    # BCACHEFS BIND MOUNTS (Subvolumes)
    "/nix" = {
      device = "/mnt/bcachefs/nix";
      fsType = "none";
      options = ["bind"];
      neededForBoot = true;
      depends = ["/mnt/bcachefs"];
    };

    "/persist" = {
      device = "/mnt/bcachefs/persist";
      fsType = "none";
      options = ["bind"];
      neededForBoot = true;
      depends = ["/mnt/bcachefs"];
    };

    "/var/log" = {
      device = "/mnt/bcachefs/log";
      fsType = "none";
      options = ["bind"];
      depends = ["/mnt/bcachefs"];
    };

    "/media" = {
      device = "/mnt/bcachefs/media";
      fsType = "none";
      options = ["bind"];
      depends = ["/mnt/bcachefs"];
    };

    # IMPERMANENCE (RAM disk)
    "/" = {
      device = "none";
      fsType = "tmpfs";
      options = ["defaults" "size=4G" "mode=755"];
      neededForBoot = true;
    };
  };

  # Special rules for /media - no CoW
  systemd.tmpfiles.rules = [
    "d /mnt/bcachefs/media 0755 root root - -"
    "h /mnt/bcachefs/media - - - - +C"
  ];

  # Enable automatic scrub of bcachefs pool
  # `enable` is required: fileSystems/interval alone do nothing, and for months
  # no scrub timer existed on either host.
  services.bcachefs.autoScrub = {
    enable = true;
    fileSystems = ["/mnt/bcachefs"];
    interval = "weekly";
  };

  ##########
  # BCACHEFS INFRASTRUCTURE SCRIPT
  ##########
  # Sørger for at mapperne findes og sætter filsystem-indstillinger
  system.activationScripts.bcachefs-infrastructure = {
    text = ''
      echo "Konfigurerer bcachefs infrastruktur..."
      TOOL=${pkgs.bcachefs-tools}/bin/bcachefs
      POOL="/mnt/bcachefs"

      # Opret mapperne hvis de ikke findes på bcachefs
      mkdir -p $POOL/nix $POOL/persist $POOL/log $POOL/media

      # Routing. Activation scripts run with a minimal PATH that does not
      # contain bcachefs-tools, so every call goes through $TOOL: the bare
      # `bcachefs` these lines used to call was "command not found", hidden by
      # `|| true`, and the replica settings were never applied by this script.
      $TOOL set-file-option --data_replicas=2 --promote_target=ssd --foreground_target=ssd --background_target=hdd $POOL/persist || true
      $TOOL set-file-option --data_replicas=2 --promote_target=ssd --foreground_target=ssd --background_target=ssd $POOL/nix || true
      $TOOL set-file-option --data_replicas=1 --promote_target=hdd --foreground_target=hdd --background_target=hdd $POOL/media || true

      # Sæt globale indstillinger for filsystemet.
      # Metadata is double-replicated like on pc-anders, so one failed disk does
      # not take the journal/btree with it. No --metadata_target here: the
      # server has only one SSD, and pinning the target to it while asking for
      # two replicas would leave the second replica without an eligible device.
      $TOOL set-fs-option \
        --metadata_replicas=2 \
        --errors=fix_safe \
        --compression=lz4 \
        --background_compression=zstd \
        ${bcachefs_device} || true
    '';
  };
}
