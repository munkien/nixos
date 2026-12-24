{
  inputs,
  lib,
  config,
  ...
}: {
  imports = [
    inputs.preservation.nixosModules.preservation
  ];

  fileSystems."/persist".neededForBoot = lib.mkDefault (lib.mkIf config.preservation.enable true);

  systemd.tmpfiles.rules = [
    # /persist is a bind of a directory on the bcachefs pool, so its mode
    # comes from the underlying directory rather than the mount. Keep it
    # root-owned: an unprivileged owner here can rename top-level preserved
    # state (etc/ssh, var/lib/comin, ...) that root services later trust.
    "d /persist 0755 root root -"
  ];

  preservation = {
    enable = lib.mkDefault true;
    preserveAt."/persist" = {
      directories = [
        "/var/lib/systemd/coredump"
        "/var/lib/bluetooth"
        "/var/lib/systemd/timers"
        "/var/lib/tailscale"
        "/var/log/journal"
        "/var/lib/nixos"
      ];

      files = [
        {
          file = "/etc/ssh/ssh_host_rsa_key";
          how = "symlink";
          configureParent = true;
        }
        {
          file = "/etc/ssh/ssh_host_ed25519_key";
          how = "symlink";
          configureParent = true;
        }
        {
          file = "/etc/ssh/ssh_host_ed25519_key.pub";
          how = "symlink";
          configureParent = true;
        }
        {
          file = "/etc/machine-id";
          inInitrd = true;
        }
        {
          file = "/etc/adjtime";
          inInitrd = true;
        }
      ];
    };
  };
}
