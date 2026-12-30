{pkgs, ...}: let
  bcachefs_device = "UUID=fe8de683-7e92-4cc0-ace2-8ce2bccfa296";
in {
  environment.systemPackages = with pkgs; [
    bcachefs-tools
    gparted
  ];

  # Swap Config: 100% of RAM as compressed swap gives the kernel room to page
  # out cold pages instead of stalling under memory pressure.
  zramSwap = {
    enable = true;
    memoryPercent = 100;
    priority = 100;
  };

  # The kernel defaults assume swap on disk. zram swap is cheap, so push cold
  # pages out early and one at a time, rather than waiting until RAM is full and
  # thrashing (the 2026-12-13 freeze). Values follow Fedora and Pop!_OS.
  boot.kernel.sysctl = {
    "vm.swappiness" = 180;
    "vm.page-cluster" = 0;
    "vm.watermark_boost_factor" = 0;
    "vm.watermark_scale_factor" = 125;
  };

  # File System
  fileSystems = {
    # BOOT
    "/boot" = {
      device = "/dev/disk/by-uuid/1D9E-C58C";
      fsType = "vfat";
      options = ["fmask=0077" "dmask=0077"];
      neededForBoot = true;
    };

    # BCACHEFS MOUNT (Pool)
    "/mnt/bcachefs" = {
      device = bcachefs_device;
      fsType = "bcachefs";
      options = [
        "noatime"
        "discard"
        "degraded"
      ];
      neededForBoot = true;
    };

    # BCACHEFS BIND MOUNTS (Subvolumes)
    "/scratch" = {
      device = "/mnt/bcachefs/@scratch";
      fsType = "none";
      options = ["bind"];
      neededForBoot = false;
      depends = ["/mnt/bcachefs"];
    };
    "/persist" = {
      device = "/mnt/bcachefs/@persist";
      fsType = "none";
      options = ["bind"];
      neededForBoot = true;
      depends = ["/mnt/bcachefs"];
    };

    "/var/log" = {
      device = "/mnt/bcachefs/@log";
      fsType = "none";
      options = ["bind"];
      neededForBoot = true;
      depends = ["/mnt/bcachefs"];
    };

    "/home" = {
      device = "/mnt/bcachefs/@home";
      fsType = "none";
      options = ["bind"];
      neededForBoot = true;
      depends = ["/mnt/bcachefs"];
    };

    # /home is already persistent on @home, so /persist/home/munkien must be
    # the same directory rather than a second, divergent copy. Bind the real
    # home onto the /persist path; preservation rules for subdirectories under
    # /home/munkien were removed because they are what created the split view.
    "/persist/home/munkien" = {
      device = "/home/munkien";
      fsType = "none";
      options = ["bind"];
      depends = ["/home" "/persist"];
    };

    "/nix" = {
      device = "/mnt/bcachefs/@nix";
      fsType = "none";
      options = ["bind"];
      neededForBoot = true;
      depends = ["/mnt/bcachefs"];
    };
  };

  # `enable` is required: fileSystems/interval alone do nothing, and for months
  # no scrub timer existed on either host.
  services.bcachefs.autoScrub = {
    enable = true;
    fileSystems = ["/mnt/bcachefs"];
    interval = "weekly";
  };

  systemd = {
    # /scratch is a shared scratch area (world-writable), but it had no sticky
    # bit, so any local uid -- including every service account -- could rename
    # or replace entries it does not own, such as /scratch/ci-runner, which a
    # root oneshot then chowns. With the sticky bit only an entry's owner (or
    # the directory's owner) can do that, as in /tmp.
    tmpfiles.rules = ["z /scratch 1777 - - -"];

    services = {
      # Cap RAM-backed POSIX shared memory (Electron/Chromium, ML runtimes):
      # systemd mounts /dev/shm itself at 50% of RAM (16G) and ignores an fstab
      # entry, so remount it early at 4G via a oneshot instead.
      dev-shm-size = {
        description = "Cap /dev/shm tmpfs at 4G";
        wantedBy = ["sysinit.target"];
        before = ["sysinit.target"];
        # Without this, systemd adds an implicit After=sysinit.target, which
        # conflicts with Before=sysinit.target and drops the start job.
        unitConfig.DefaultDependencies = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.util-linux}/bin/mount -o remount,size=4G,mode=1777,nosuid,nodev /dev/shm";
        };
      };

      bcachefs-infrastructure = {
        description = "Apply bcachefs infrastructure options";
        path = [pkgs.bcachefs-tools];
        script = ''
          echo "bcachefs infrastructure"
          POOL="/mnt/bcachefs"

          # Ensure the directories exist
          mkdir -p $POOL/{@scratch,@home,@persist,@nix,@log}

          bcachefs set-fs-option \
            --metadata_target=ssd \
            --metadata_replicas=2 \
            --errors=fix_safe \
            --compression=lz4 \
            --background_compression=zstd \
            /dev/disk/by-uuid/fe8de683-7e92-4cc0-ace2-8ce2bccfa296 || true

          bcachefs set-file-option --data_replicas=1 --promote_target=ssd  --foreground_target=sata --background_target=hdd $POOL/@scratch || true
          bcachefs set-file-option --data_replicas=2 --promote_target=ssd  --foreground_target=ssd --background_target=hdd $POOL/@home || true
          bcachefs set-file-option --data_replicas=2 --promote_target=ssd  --foreground_target=ssd --background_target=hdd $POOL/@persist || true
          bcachefs set-file-option --data_replicas=2 --promote_target=ssd  --foreground_target=ssd --background_target=ssd $POOL/@nix || true
          bcachefs set-file-option --data_replicas=1 --promote_target=sata --foreground_target=sata --background_target=hdd $POOL/@log || true
        '';
        serviceConfig = {
          Type = "oneshot";
          User = "root";
        };
      };
    };

    timers.bcachefs-infrastructure = {
      description = "Timer to delay bcachefs infrastructure setup after boot";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "120";
        Unit = "bcachefs-infrastructure.service";
      };
    };
  };

  ##########
  # Impermanence
  #########
  fileSystems."/" = {
    device = "none";
    fsType = "tmpfs";
    options = ["defaults" "size=4G" "mode=755"];
    neededForBoot = true;
  };
}
