_: {
  virtualisation.quadlet.containers.homeassistant = {
    containerConfig = {
      image = "ghcr.io/home-assistant/home-assistant:stable";
      name = "homeassistant";

      environments.TZ = "Europe/Copenhagen";

      volumes = [
        "/persist/var/lib/homeassistant:/config"
        "/etc/localtime:/etc/localtime:ro"
        "/run/dbus:/run/dbus:ro"
      ];

      # Was arion's `network_mode = "host"`; quadlet expresses it as the `host`
      # network. Same semantics: the container shares the host netns.
      networks = ["host"];
      # Was arion's `privileged = true`; podman flag, no quadlet option.
      podmanArgs = ["--privileged"];
    };
    # arion wired every container behind network-online.target; quadlet adds no
    # ordering. Restored explicitly.
    unitConfig = {
      After = ["network-online.target"];
      Wants = ["network-online.target"];
    };
  };
}
