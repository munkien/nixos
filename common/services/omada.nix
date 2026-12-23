_: {
  systemd.tmpfiles.rules = [
    "d /var/lib/omada/data 0755 root root -"
    "d /var/lib/omada/work 0755 root root -"
    "d /var/lib/omada/logs 0755 root root -"
  ];

  virtualisation.quadlet.containers.omada = {
    containerConfig = {
      image = "docker.io/mbentley/omada-controller:6.2";
      name = "omada-controller";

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
    # arion wired every container behind network-online.target; quadlet adds no
    # ordering. Restored explicitly -- omada binds host ports and starts
    # mongodb, so it is the most sensitive to a network race at boot.
    unitConfig = {
      After = ["network-online.target"];
      Wants = ["network-online.target"];
    };
  };

  # Exposure (firewall) is declared by the host via my.services.

  preservation.preserveAt."/persist" = {
    directories = [
      "/var/lib/omada"
    ];
  };
}
