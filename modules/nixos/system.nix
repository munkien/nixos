{
  lib,
  pkgs,
  ...
}: {
  services = {
    journald.settings.Journal = {
      SystemMaxUse = "200M";
      MaxFileSec = "14day";
    };

    locate = {
      enable = true;
      package = pkgs.plocate;
      interval = "hourly";
    };

    tuned = {
      enable = true;
      settings.dynamic_tuning = true;
    };
  };

  # Resource history for post-mortems of freezes: `atop -r /var/log/atop/atop_YYYYMMDD`
  # then `b HH:MM` to jump to a time. The upstream 600s interval would miss a
  # 2-minute meltdown, so sample every 15s and keep a week (/var/log persists).
  programs.atop.enable = true;

  systemd = {
    oomd = {
      enable = true;
      enableRootSlice = true;
      enableUserSlices = true;
      enableSystemSlice = true;
      # Act sooner: with zram the box can thrash to a full freeze within ~2 min
      # without the kernel OOM killer firing (see the 2026-12-13 freeze).
      settings.OOM.DefaultMemoryPressureDurationSec = "15s";
    };

    # Desktop apps live in user slices, so the user slice is where oomd acts;
    # its threshold is 80% pressure. Root/system keep the default as a last
    # resort. The root slice also kills when zram swap is nearly full
    # (SwapUsedLimit, default 90%).
    slices = {
      "-".sliceConfig.ManagedOOMSwap = "kill";
      "user".sliceConfig.ManagedOOMMemoryPressureLimit = "80%";
    };
    user = {
      # Soft ceiling for user applications: above 16G the kernel reclaims cold
      # pages to zram instead of letting the whole machine stall. This does not
      # kill anything; systemd-oomd remains the emergency brake.
      slices."app".sliceConfig.MemoryHigh = "16G";
      units."slice".text = lib.mkForce ''
        [Slice]
        ManagedOOMMemoryPressure=kill
        ManagedOOMMemoryPressureLimit=80%
      '';
    };

    services = {
      atop.environment = {
        LOGINTERVAL = "15";
        LOGGENERATIONS = "7";
      };
      systemd-machine-id-commit.enable = false;
    };
  };

  # Required for tmpfs root: /etc is ephemeral, so imperatively created users or
  # changed passwords would be lost on reboot. All accounts are declared in Nix
  # and use hashedPasswordFile / hashedPassword (see users/munkien/default.nix).
  # Guarded by the `stateless-root-requires-immutable-users` assertion.
  users = {
    mutableUsers = false;
    users.root.hashedPassword = "$y$jFT$G4A4efQj5fPKiajbtllMI.$0.ejwCo57NJ5Vw0plf9lK9cIp3rVIeqfMKwZeJCDUXD";
  };
}
