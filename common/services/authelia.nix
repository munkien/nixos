{
  config,
  pkgs,
  ...
}: let
  quadlet = import ./quadlet-defaults.nix;

  # Temporary workaround for Proton Pass creating ML-DSA/EdDSA WebAuthn
  # credentials it cannot sign with (AuthenticatorError(38)). Put ES256 first
  # in Authelia's hardcoded algorithm list until Proton Pass 1.47.0 ships the
  # signing fix, then drop the patch and go back to the upstream image.
  autheliaPatched = pkgs.authelia.overrideAttrs (old: {
    patches = (old.patches or []) ++ [../../packages/authelia-webauthn-algorithms.patch];
  });

  autheliaImage = pkgs.dockerTools.buildImage {
    name = "localhost/authelia-patched";
    tag = "4.39.28";
    copyToRoot = pkgs.buildEnv {
      name = "authelia-root";
      paths = [autheliaPatched pkgs.cacert pkgs.wget];
      pathsToLink = ["/bin" "/etc/ssl"];
    };
    config = {
      Entrypoint = ["/bin/authelia"];
      Cmd = ["--config" "/config/configuration.yml"];
      Env = [
        "PATH=/bin"
        "SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt"
      ];
    };
  };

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

  virtualisation.quadlet.containers.authelia = quadlet.mkContainer {
    containerConfig = {
      # Locally built from the same nixpkgs Authelia 4.39.28 with the temporary
      # WebAuthn algorithm patch above; switch back to the digest-pinned
      # upstream image once Proton Pass 1.47.0 is available.
      image = "docker-archive:${autheliaImage}";
      name = "authelia";

      # Probe /api/health directly instead of calling the image's
      # healthcheck.sh: that script exits 0 immediately unless
      # X_AUTHELIA_HEALTHCHECK is set, and the shipped image does not set it.
      # wget is the tool the script itself uses and is present in the image.
      healthCmd = "wget --quiet --no-check-certificate --tries=1 --spider http://127.0.0.1:9091/api/health || exit 1";
      healthStartPeriod = "1m";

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
  };
}
