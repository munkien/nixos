{
  config,
  lib,
  pkgs,
  ...
}: let
  # Settings are attrsets in ./homeassistant-config.nix, rendered here.
  #
  # Only `template:` is declared, and that is the point: a full YAML would have
  # to reproduce every integration HA has set up through its UI, which is not
  # attrsets but .storage -- and pinning that would mean hand-maintaining a
  # mirror that silently diverges. `!include` is not available either, because
  # HA's configuration.yaml is bind-mounted from the store and the include
  # target would have to be alongside it, writable, which the store is not.
  #
  # So this file owns `default_config` + `template`, and HA keeps writing its
  # own state under /config for everything else.
  hassYaml = pkgs.writeText "configuration.yaml" (lib.generators.toYAML {} {
    default_config = {};
    inherit (config.my.hassTemplateSensors) template;
  });
in {
  # Settings live in ./homeassistant-config.nix; imported here so a host keeps
  # importing a single homeassistant entrypoint (same shape as frigate).
  imports = [./homeassistant-config.nix];

  # Commit 5ae6bcd ("WIP") put HA's data volume at /persist/var/lib/homeassistant
  # and deleted the preservation rule in the same hunk. Both are restored here
  # to the shape every other service in this repo uses:
  #
  #   authelia  /var/lib/authelia   + preserveAt "/var/lib/authelia"
  #   omada     /var/lib/omada      + preserveAt "/var/lib/omada"
  #   frigate   /var/lib/frigate    + preserveAt "/var/lib/frigate/{config,storage}"
  #
  # Mounting the container at /persist/... directly is not equivalent to
  # preserving /var/lib/homeassistant: preservation binds
  # /persist/var/lib/homeassistant over /var/lib/homeassistant, so a volume
  # that points at /persist/... bypasses the bind entirely and depends on
  # /persist being mounted first -- which it is, but only because of
  # neededForBoot, so the container's data path was resting on an ordering
  # guarantee instead of on the preservation contract.
  #
  # HA's /config holds .storage (every integration and UI helper), the recorder
  # database and the event cache. Before 5ae6bcd it was preserved; after, the
  # only thing keeping it was that /persist happened to be mounted.
  preservation.preserveAt."/persist" = {
    directories = ["/var/lib/homeassistant"];
  };

  systemd.tmpfiles.rules = [
    "d /var/lib/homeassistant 0755 root root -"
  ];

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
        # /config stays a real, writable volume: HA owns .storage, the recorder
        # db and its own caches in there. Only configuration.yaml is replaced.
        "/var/lib/homeassistant:/config"
        "${hassYaml}:/config/configuration.yaml:ro"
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
