let
  quadlet = import ./quadlet-defaults.nix;
in {
  # Same shape as every other service: the container mounts /var/lib/<name> and
  # preservation binds /persist/var/lib/<name> over it. The volume used to point
  # at /persist/var/lib/matterjs directly, so the data is already where the bind
  # expects it. Podman does not create a missing bind source, hence the `d`.
  preservation.preserveAt."/persist".directories = ["/var/lib/matterjs"];
  systemd.tmpfiles.rules = ["d /var/lib/matterjs 0755 root root -"];

  virtualisation.quadlet.containers.matterjs-server = quadlet.mkContainer {
    containerConfig = {
      # Pinned explicit release + manifest-list digest; updates are deliberate
      # Nix bumps (see ./quadlet-defaults.nix).
      image = "ghcr.io/matter-js/matterjs-server:1.6.2@sha256:586a52ccca1f6818f852751c0df6668a5111fc25384bb24478a27b566b994dbb";
      name = "matterjs-server";

      # The image's healthcheck.sh probes /health on the configured listen
      # address. Startup allows 15 minutes for Matter commissioning/network setup.
      healthCmd = "/usr/local/bin/healthcheck.sh";
      healthInterval = "60s";
      healthTimeout = "10s";
      healthRetries = 6;
      healthStartPeriod = "15m";

      volumes = [
        "/var/lib/matterjs:/data"
      ];

      # Was arion's `network_mode = "host"`.
      networks = ["host"];
    };
  };
}
