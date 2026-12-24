{
  config,
  lib,
  pkgs,
  ...
}: let
  quadlet = import ./quadlet-defaults.nix;

  # Settings are declared as attrsets in config.nix and rendered here. Writing
  # frigate's YAML by hand in a Nix string meant a misspelled key was invisible
  # until frigate failed at runtime; as attrsets it is a type error.
  frigateYaml = pkgs.writeText "frigate-config.yml" (lib.generators.toYAML {} config.my.frigateSettings);
in {
  # Settings live in ./frigate/config.nix. Imported here rather than in the host
  # so a host keeps importing a single frigate entrypoint.
  imports = [./frigate/config.nix];

  # The config is bind-mounted from the store rather than copied in by an
  # activation script, which never converges on a running system. Frigate also
  # writes its own state into /config (the database), so that directory stays a
  # real volume.
  # Exposure (vhost + firewall) is declared by the host via my.services.

  age.secrets."frigate" = {
    rekeyFile = ../../secrets/services/frigate.age;
    mode = "0400";
  };

  age.secrets."frigate-mqtt-env" = {
    rekeyFile = ../../secrets/services/frigate-mqtt-env.age;
    mode = "0400";
  };

  # Frigate keeps its database and its own state under /var/lib/frigate, which
  # on this host is a plain directory on a tmpfs `/` -- see
  # hosts/server-home-1/filesystem.nix. Without preservation the driver
  # database and the pending-capture tree are rebuilt from scratch on every
  # reboot.
  #
  # Scope is `config` and `storage` only:
  #
  #   - `/media/frigate`, where the recordings actually live, is already on the
  #     bcachefs `/media` bind and needs nothing here.
  #
  # Recordings still in `storage` before they are moved to /media are the
  # expensive thing to lose, and they were being lost until now.
  preservation.preserveAt."/persist" = {
    directories = [
      "/var/lib/frigate/config"
      "/var/lib/frigate/storage"
    ];
  };

  systemd.tmpfiles.rules = [
    # Remove the config the retired activation script used to copy here. Left in
    # place it would sit underneath the bind mount and drift silently.
    "r /var/lib/frigate/config/config.yml"
  ];

  virtualisation.quadlet.containers.frigate = quadlet.mkContainer {
    containerConfig = {
      # Pinned explicit release + manifest-list digest; updates are deliberate
      # Nix bumps (see ./quadlet-defaults.nix).
      image = "ghcr.io/blakeblackshear/frigate:0.18.4@sha256:8fb6d291e58e6ace8bf597a88090b54a4227f01f52573f3c7aec421e3de9821b";
      name = "frigate";

      # Mirror the image's own healthcheck: /api/version answers only after
      # the web server is up, and stopping must not count as unhealthy.
      healthCmd = "test -f /dev/shm/.frigate-is-stopping && exit 0; curl --fail --silent --show-error http://127.0.0.1:5000/api/version || exit 1";
      healthInterval = "15s";
      healthStartPeriod = "5m";

      # Not --privileged. Frigate needs the render node for VAAPI (below) and
      # CAP_PERFMON to read GPU utilisation; --privileged handed it every host
      # device and capability on top, in a container that talks to cameras.
      addCapabilities = ["PERFMON"];

      # Frame buffers live in /dev/shm. This used to be a world-writable (1777)
      # host directory bind-mounted in, where frigate also writes the resolved
      # go2rtc.yaml -- camera URLs with credentials -- readable from the host.
      # A container-private shm of the same size keeps it inside the container.
      shmSize = "1g";

      devices = [
        "/dev/dri/renderD128:/dev/dri/renderD128"
      ];
      volumes = [
        "/var/lib/frigate/config:/config"
        "${frigateYaml}:/config/config.yml:ro"
        "/media/frigate:/media/frigate"
        "/etc/localtime:/etc/localtime:ro"
      ];
      environmentFiles = [
        config.age.secrets."frigate".path
        config.age.secrets."frigate-mqtt-env".path
      ];
      # Loopback only: only Caddy reaches the web UI (and Gatus checks it on
      # localhost). There is no direct firewall opening for these ports.
      publishPorts = [
        "127.0.0.1:8554:8554"
        "127.0.0.1:5000:5000"
      ];
      # `.ref` ("internal_net.network"), not the bare name: only the former
      # makes quadlet order this unit after the network's own unit. With the
      # bare name frigate could start before the network existed.
      networks = [config.virtualisation.quadlet.networks.internal_net.ref];
    };
    after = ["mosquitto.service"];
  };
}
