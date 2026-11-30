_: {
  virtualisation.quadlet.containers.homeassistant = {
    containerConfig = {
      image = "ghcr.io/home-assistant/home-assistant:stable";
      name = "homeassistant";

      # `:stable` is a floating tag. Without OptIn, `podman auto-update` (the
      # timer is enabled in common/services/podman.nix) skips this container
      # entirely, so the tag silently drifts while the local image goes stale.
      # That is how this host ended up running a 4-month-old HA against
      # .storage written by a newer one, which crash-looped on startup with
      # UnsupportedStorageVersionError. OptIn makes the daily timer pull and
      # restart when the tag moves.
      autoUpdate = "registry";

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
