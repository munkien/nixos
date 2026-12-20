{
  config,
  pkgs,
  ...
}: let
  autheliaConfig = pkgs.writeText "authelia-config.yml" ''
    theme: dark
    default_2fa_method: totp

    server:
      address: 'tcp://0.0.0.0:9091'
      endpoints:
        authz:
          forward-auth:
            implementation: 'ForwardAuth'

    log:
      level: info

    authentication_backend:
      file:
        path: /secrets/users_database.yml

    session:
      cookies:
        - name: 'authelia_session'
          domain: 'munkie.dk'
          authelia_url: 'https://authelia.munkie.dk'
          expiration: '1 hour'
          inactivity: '5 minutes'
        - name: 'authelia_session'
          domain: 'server-home-1.home.arpa'
          authelia_url: 'https://server-home-1.home.arpa'
          expiration: '1 hour'
          inactivity: '5 minutes'

    storage:
      local:
        path: /config/db.sqlite3

    notifier:
      filesystem:
        filename: /config/notifications.txt

    access_control:
      default_policy: deny
      rules:
        - domain: "*.munkie.dk"
          policy: two_factor
  '';
in {
  systemd.tmpfiles.rules = [
    "d /var/lib/authelia 0755 root root -"
  ];

  preservation.preserveAt."/persist" = {
    directories = [
      "/var/lib/authelia"
    ];
  };

  # The config is bind-mounted from the store rather than copied in by an
  # activation script. A copy is only correct if something re-runs it, and it
  # never converges on a running system: without this, `nixos-rebuild switch`
  # left the container reading the previous generation's config.
  #
  # The remaining writable path is /var/lib/authelia, which holds authelia's own
  # state (db.sqlite3, notifications).

  # Exposure (firewall + Caddy vhost) is declared by the host via my.services.
  # The container port is published on loopback only so Caddy can reach it
  # without exposing Authelia's HTTP port on the network.

  age.secrets."authelia_env" = {
    rekeyFile = ../../secrets/services/authelia_env.age;
    mode = "0400";
    generator.script = {pkgs, ...}: ''
      # Updated the JWT variable name to match v4.38+ requirements
      echo "AUTHELIA_IDENTITY_VALIDATION_RESET_PASSWORD_JWT_SECRET=$(${pkgs.openssl}/bin/openssl rand -hex 64)"
      echo "AUTHELIA_SESSION_SECRET=$(${pkgs.openssl}/bin/openssl rand -hex 64)"
      echo "AUTHELIA_STORAGE_ENCRYPTION_KEY=$(${pkgs.openssl}/bin/openssl rand -hex 64)"
    '';
  };

  age.secrets."authelia_users" = {
    rekeyFile = ../../secrets/services/authelia_users.age;
    mode = "0400";
  };

  virtualisation.quadlet.containers.authelia = {
    containerConfig = {
      # Fully qualified on purpose: `autoUpdate = "registry"` makes podman refuse
      # to start a container whose image uses a short name --
      #   Error: short name: auto updates require fully-qualified image reference
      # -- and `authelia/authelia:latest` has no registry host. Docker Hub.
      image = "docker.io/authelia/authelia:latest";
      # Floating tag: opt in to the podman auto-update timer so it does not
      # silently drift (see common/services/podman.nix).
      autoUpdate = "registry";
      name = "authelia";

      volumes = [
        "/var/lib/authelia:/config"
        "${autheliaConfig}:/config/configuration.yml:ro"
        # Mount the immutable secret to a separate path to bypass the chown failure
        "${config.age.secrets."authelia_users".path}:/secrets/users_database.yml:ro"
        "/etc/localtime:/etc/localtime:ro"
      ];

      environmentFiles = [
        config.age.secrets."authelia_env".path
      ];

      publishPorts = [
        "127.0.0.1:9091:9091"
      ];
    };
    # arion wired every container behind network-online.target; quadlet adds no
    # ordering. Restored explicitly: authelia reaches ACME and the session
    # backend over the network at start.
    unitConfig = {
      After = ["network-online.target"];
      Wants = ["network-online.target"];
    };
  };
}
