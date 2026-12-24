_: let
  quadlet = import ./quadlet-defaults.nix;
in {
  systemd.tmpfiles.rules = [
    "d /var/lib/omada/data 0755 root root -"
    "d /var/lib/omada/work 0755 root root -"
    "d /var/lib/omada/logs 0755 root root -"
  ];

  virtualisation.quadlet.containers.omada = quadlet.mkContainer {
    containerConfig = {
      # Pinned to the 6.2 patch release + digest (not bumped across the 6.4
      # major line here; that is a separate controller upgrade). See
      # ./quadlet-defaults.nix for the pinning policy.
      image = "docker.io/mbentley/omada-controller:6.2.14.11@sha256:cac93e48ec3bef1d73acfe104f0ea3ddb54a4bf6eebce3d9d983acf27de67ac4";
      name = "omada-controller";

      # The image's healthcheck.sh queries the HTTPS management API.
      healthCmd = "/healthcheck.sh";
      healthStartPeriod = "5m";

      environments = {
        TZ = "Europe/Copenhagen";
        SHOW_SERVER_LOGS = "true";
        SHOW_MONGODB_LOGS = "false";
      };

      volumes = [
        "/var/lib/omada/data:/opt/tplink/EAPController/data"
        "/var/lib/omada/work:/opt/tplink/EAPController/work"
        "/var/lib/omada/logs:/opt/tplink/EAPController/logs"
        "/etc/localtime:/etc/localtime:ro"
      ];

      # Was arion's `network_mode = "host"`.
      networks = ["host"];
      # Was arion's `stop_grace_period = "60s"`.
      stopTimeout = 60;
    };
  };

  # Exposure (firewall) is declared by the host via my.services.

  preservation.preserveAt."/persist" = {
    directories = [
      "/var/lib/omada"
    ];
  };
}
