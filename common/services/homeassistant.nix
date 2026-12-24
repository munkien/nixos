{
  config,
  pkgs,
  ...
}: let
  quadlet = import ./quadlet-defaults.nix;

  # configuration.yaml is written as text, not via lib.generators.toYAML,
  # because one line has to be a YAML tag: `themes: !include_dir_merge_named
  # themes`. A generator can only emit scalars, so it quotes that value and HA
  # then reads it as a literal string instead of an include -- the themes
  # silently stop loading, which is exactly the failure this commit is undoing.
  # Everything else here is a plain scalar and would be fine either way.
  #
  # History worth keeping: 2fcd3e2 introduced this file with only
  # `default_config` + `template` and bind-mounted it over the /config copy.
  # The blocks below were in that copy and were hidden by the mount, so they
  # stopped loading -- themes and the reverse-proxy trust config.
  # They are reproduced here from the last readable copy (August 2025,
  # /persist/ImportantData/.../homeassistant/configuration.yaml), which is also
  # the only reason `automation: !include` is known to have been commented out
  # rather than active: the automations are all `restored: True` in the entity
  # registry, i.e. they came from .storage, not from automations.yaml.
  #
  # `influxdb:` was in that August copy too and 86b4557 restored it -- but no
  # InfluxDB has run on this host since, so the restore only bought a startup
  # error on every boot:
  #
  #   ERROR [influxdb.config_flow] Cannot connect to InfluxDB ... localhost:8086
  #   ... Connection refused
  #
  # It is deliberately absent now. Config copied out of an old /config is not
  # automatically wanted config: each block has to still have a service behind
  # it. Re-add it only together with an actual InfluxDB container.
  #
  # `http:` went the same way, for a different reason. 86b4557 restored it to
  # put `trusted_proxies` and `use_x_forwarded_for` back -- but HA had already
  # migrated HTTP config to .storage/http on 2026-08-08 (`yaml_migration_done:
  # true`), and it warns that the YAML block is IGNORED and must be removed:
  #
  #   The HTTP configuration in configuration.yaml has already been migrated
  #   ... This stops working in version 2027.2.0. Please address before upgrading.
  #
  # So the restored block never took effect: .storage/http holds x_frame_options,
  # login_attempts_threshold, ssl_profile, ip_ban_enabled, server_port and
  # cors_allowed_origins -- and NOT trusted_proxies. Proxy trust has to be set
  # under Settings > System > Network, which is the only place HA reads it now.
  # Keeping the block here would both do nothing and break the 2027.2 upgrade.
  #
  # Anything added here must also be added to that mental model: the store file
  # is the only configuration.yaml HA sees, so an omitted block is not "still in
  # /config somewhere", it is gone.
  hassTemplateYaml = (pkgs.formats.yaml {}).generate "hass-template.yaml" {
    inherit (config.my.hassTemplateSensors) template;
  };

  # shell_command: is its own top-level key, not part of template:. Rendered
  # separately and spliced in below so it does not have to be appended to the
  # heredoc by hand.
  hassShellCommandYaml = (pkgs.formats.yaml {}).generate "hass-shell-command.yaml" {
    shell_command = config.my.hassShellCommands;
  };

  hassYaml = pkgs.runCommand "configuration.yaml" {} ''
    {
      cat <<'HEADER'
    %YAML 1.1
    ---
    default_config: {}

    # Themes are a directory of YAML files next to this one, so this stays a
    # tag, not a string.
    frontend:
      themes: !include_dir_merge_named themes

    # Without this line no automation from automations.yaml is loaded at all.
    # The UI writes automations there, and any automation created in the UI
    # silently never fires -- the four pre-existing automations look active
    # only because they were migrated into .storage as `restored: True`
    # before this file took over /config/configuration.yaml. Anything added to
    # automations.yaml after that point needs this include to run.
    automation: !include automations.yaml

    HEADER
      # Skip the generated file's own `%YAML 1.1` and `---` lines: the block is
      # being spliced into an existing document, not starting a new one.
      tail -n +3 ${hassTemplateYaml}
      tail -n +3 ${hassShellCommandYaml}
    } > $out
  '';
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

  # configuration.yaml includes both automations.yaml and themes/. They live in
  # the persistent /config volume, not in Nix, so nothing else creates them on
  # a fresh install and HA fails to load the includes. `f` only creates the file
  # if it is missing (existing UI-written automations are left untouched), and
  # `d` creates the directory without deleting anything.
  systemd.tmpfiles.rules = [
    "d /var/lib/homeassistant 0755 root root -"
    "f /var/lib/homeassistant/automations.yaml 0644 root root []"
    "d /var/lib/homeassistant/themes 0755 root root -"
  ];

  virtualisation.quadlet.containers.homeassistant = quadlet.mkContainer {
    containerConfig = {
      # Pinned explicit release + manifest-list digest. This replaces the old
      # `:stable` + auto-update combination that let a 4-month-old local image
      # run against a newer `.storage` schema and crash-loop on startup; with
      # the image pinned, HA and its data only move together on a deliberate
      # Nix bump. See the pinning policy in ./quadlet-defaults.nix.
      image = "ghcr.io/home-assistant/home-assistant:2026.12.3@sha256:fa89e5dd48140095bf5294949a4c8fdf5fd1bcf25bd2ef5b94638a68a140bbae";
      name = "homeassistant";

      # The image ships no HEALTHCHECK. The web UI root answers once the HTTP
      # listener is up; curl is installed in the Home Assistant image.
      healthCmd = "curl --fail --silent --show-error --output /dev/null http://127.0.0.1:8123/ || exit 1";
      healthStartPeriod = "5m";

      environments.TZ = "Europe/Copenhagen";

      volumes = [
        # /config stays a real, writable volume: HA owns .storage, the recorder
        # db and its own caches in there. Only configuration.yaml is replaced.
        "/var/lib/homeassistant:/config"
        "${hassYaml}:/config/configuration.yaml:ro"
        "/etc/localtime:/etc/localtime:ro"
      ];

      # Was arion's `network_mode = "host"`; quadlet expresses it as the `host`
      # network. Same semantics: the container shares the host netns.
      networks = ["host"];
      # No --privileged and no host D-Bus: HA only needs raw/net-admin for
      # discovery and ICMP ping, and there is no Bluetooth or USB passthrough
      # on this host. A compromised HA integration must not be able to mount
      # the host disk or talk to systemd over D-Bus.
      addCapabilities = ["NET_ADMIN" "NET_RAW"];
    };
    after = ["mosquitto.service"];
  };
}
