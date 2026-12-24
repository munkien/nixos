{
  pkgs,
  lib,
  ...
}: {
  boot = {
    # Architecture-aware bootloader configuration
    loader = {
      # Disable systemd-boot for ARM/Generic, enable for x86_64
      systemd-boot = {
        enable = lib.mkDefault pkgs.stdenv.hostPlatform.isx86_64;
        memtest86.enable = lib.mkDefault pkgs.stdenv.hostPlatform.isx86_64;
        # Editing a boot entry allows init=/bin/sh from the local console.
        # Rollback only needs selecting an entry from the menu.
        editor = lib.mkDefault false;
        configurationLimit = 30;
      };

      # The systemd-boot menu is the manual rollback path, so the pause has to
      # be long enough to pick an older generation and must not depend on a
      # nixpkgs default that can change. Asserted in flake-parts/tests.nix.
      timeout = lib.mkDefault 5;

      efi.canTouchEfiVariables = lib.mkDefault pkgs.stdenv.hostPlatform.isx86_64;
      generic-extlinux-compatible.enable = lib.mkDefault (!pkgs.stdenv.hostPlatform.isx86_64);
    };

    # Automatic Boot Assessment: DISABLED. Choosing an older generation is done
    # from the systemd-boot menu instead, which lists every entry in
    # configurationLimit (30) below.
    #
    # It used to be enabled with tries = 3, on the theory that a generation which
    # fails to boot would be rolled back automatically. That never worked on
    # hosts running comin. Boot counting depends on systemd-boot's
    # LoaderBootCountPath EFI variable, which systemd-bless-boot reads to find the
    # counter it has to clear. systemd-boot writes that variable at boot and
    # expects the entry set to stay put until the next one; but comin prunes boot
    # entries to retention.deployment_boot_entry_capacity every time it deploys,
    # polling every 60s. A deploy between boots deletes the entry the variable
    # points at, so bless then fails with
    #
    #   Can't find boot counter source file for '/loader/entries/nixos-<pruned>.conf'
    #
    # and no generation is ever marked good or bad. Worse, switch-to-configuration
    # stops and restarts systemd-bless-boot during activation; it fails, and the
    # final scan for units in a failed state makes the whole switch exit 4 with
    # "the following units failed: systemd-bless-boot.service" even though every
    # change applied.
    #
    # So the mechanism was not providing rollback, while reliably breaking
    # activation. Comin and boot counting cannot both own the boot entry set.
    #
    # What is NOT lost: the boot menu. configurationLimit = 30 and comin's
    # retention.deployment_boot_entry_capacity = 30 (modules/nixos/comin.nix)
    # together keep 30 generations on the ESP, loader.conf sets a 5s timeout,
    # and any of them can be picked at boot. That is the manual rollback path.
    # Both limits matter: comin prunes to its own capacity on every deploy, so
    # with comin's default of 3 the configurationLimit never came into play.
    #
    # Re-enabling this requires solving the entry-set ownership conflict first --
    # either comin must stop managing boot entries on hosts that use boot
    # counting, or boot counting must be dropped for comin-managed hosts. Note
    # that flake-parts/tests.nix asserts boot counting is disabled, so that
    # assertion has to change with it.
    loader.systemd-boot.bootCounting = {
      enable = lib.mkDefault false;
      tries = 3;
    };

    # Early-Boot & Persistence
    initrd = {
      availableKernelModules = ["nvme" "xhci_pci" "usbhid"];
    };

    # Stateless Environment
    tmp = {
      useTmpfs = true;
      tmpfsSize = "50%";
    };

    # Fleet-wide Kernel Tuning
    kernel = {
      sysctl = {
        "fs.inotify.max_user_watches" = 524288;
        "vm.panic_on_oom" = 0;
        # Sync, remount-ro and reboot only (128 + 32 + 16), not full SysRq.
        "kernel.sysrq" = 176;
      };
    };

    kernelParams = [
      "quiet"
      "udev.log_level=3"
    ];
  };

  # bootCounting.enable = false is NOT enough on its own. nixpkgs only uses it
  # to set systemd-boot's own "bootCounting" flag and to stop new entries being
  # written with counters; the systemd-bless-boot.service unit is still emitted
  # by systemd whenever the package ships a bootloader:
  #
  #   systemd.services.systemd-bless-boot = lib.mkIf cfg.package.withBootloader { ... };
  #
  # So the unit keeps existing and keeps running `systemd-bless-boot good`. With
  # a comin-pruned entry behind LoaderBootCountPath that command exits 1, the
  # unit lands in "failed", and switch-to-configuration's final scan for failed
  # units makes every switch exit 4 with
  # "the following units failed: systemd-bless-boot.service".
  #
  # Disabling the unit outright is the only config-level way to stop that, and
  # it is correct here: with no boot counters there is nothing for it to
  # bless or un-bless. Rollback is by picking an entry from the boot menu.
  systemd.services.systemd-bless-boot.enable = false;
}
