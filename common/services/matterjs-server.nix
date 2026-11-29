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
    serviceConfig.Restart = "unless-stopped";
  };
}
