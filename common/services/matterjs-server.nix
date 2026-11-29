{
  virtualisation.quadlet.containers.matterjs-server = {
    containerConfig = {
      image = "ghcr.io/matter-js/matterjs-server:stable";
      name = "matterjs-server";

      volumes = [
        "/persist/var/lib/matterjs:/data"
      ];

      # Was arion's `network_mode = "host"`.
      networks = ["host"];
    };
    # Kept: this one differs from quadlet's `always` default on purpose.
    serviceConfig.Restart = "unless-stopped";
    # arion wired every container behind network-online.target; quadlet adds no
    # ordering. Restored explicitly.
    unitConfig = {
      After = ["network-online.target"];
      Wants = ["network-online.target"];
    };
  };
}
