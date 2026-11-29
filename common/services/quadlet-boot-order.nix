{config, ...}: {
  # ---------------------------------------------------------------------------
  # Why this module exists
  # ---------------------------------------------------------------------------
  # server-home-1 has a tmpfs `/`. Without special handling NixOS materialises
  # `/etc` from a *service* during activation. systemd runs its generators
  # before any service, and they read config from `/etc` -- so podman's
  # generator found `/etc/containers/systemd/` empty, generated no units, and
  # every quadlet container unit showed up as:
  #
  #   authelia.service     bad    ignored
  #   frigate.service      bad    ignored
  #
  # `bad` because quadlet-nix's `systemd.packages` symlinks point at
  # /run/systemd/generator/<name>.service, which never got created.
  #
  # This was latent, not newly broken: arion started containers as ordinary
  # `systemd.services`, which never consult a generator. Only the move to
  # quadlet exposed it.
  #
  # ---------------------------------------------------------------------------
  # The fix
  # ---------------------------------------------------------------------------
  # `system.etc.overlay` mounts `/etc` as an overlay in *initrd*, with the
  # generation's `/etc` as the lower layer. That is before systemd starts and
  # therefore before generators run, so `/etc/containers/systemd/` is populated
  # when podman's generator reads it.
  #
  # Two earlier attempts, recorded so they are not repeated:
  #
  #   - `systemd.mounts` for /etc/containers/systemd: impossible. systemd.generator(7)
  #     states generators run "before unit files are loaded", so no mount unit can
  #     precede them.
  #   - `fileSystems` with neededForBoot: infinite recursion, because `fileSystems`
  #     feeds `boot.supportedFilesystems`, which quadlet-nix reads.
  #
  # `mutable = true` avoids the sysusers/userborn assertion; the /etc upper layer
  # lives on the tmpfs and is discarded on reboot, which is what we want.
  system.etc.overlay = {
    enable = true;
    mutable = true;
  };

  # The overlay needs these in initrd. Linux 6.6+ required for switchable
  # systems; this host tracks linuxPackages_latest.
  boot.initrd.availableKernelModules = [
    "loop"
    "erofs"
    "overlay"
  ];

  # Assert rather than silently boot into the broken state: if the overlay is
  # ever disabled, quadlet containers stop working on this host and the failure
  # mode is invisible (units report `bad`, nothing starts).
  assertions = [
    {
      assertion = config.virtualisation.quadlet.containers != {} -> config.system.etc.overlay.enable;
      message = ''
        quadlet containers are declared but system.etc.overlay is disabled.

        This host has a tmpfs /. Without the /etc overlay, /etc comes up after
        systemd's generators have run, so podman's generator sees an empty
        /etc/containers/systemd and generates no units. Every container unit
        then reports as `bad` and nothing starts.
      '';
    }
  ];
}
