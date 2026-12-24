{
  config,
  lib,
  ...
}: let
  cfg = config.my.gatus;
  services = config.my.services;

  # Three failures in a row before alerting, two successes before resolving:
  # a container restarting after a failed healthcheck should not page anyone.
  alerts = lib.optional cfg.ntfy.enable {
    type = "ntfy";
    failure-threshold = 3;
    success-threshold = 2;
    send-on-resolved = true;
  };

  # One TCP check per declared service. Derived from my.services (ADR 0002,
  # decision 4) instead of a hand-written list, which is how this file came to
  # watch two services out of ten. Gatus does not check itself: if it is down
  # nothing is left running to alert, so a check of its own port adds nothing.
  localEndpoints =
    lib.mapAttrsToList (name: s: {
      inherit name alerts;
      group = "Local";
      url = "tcp://127.0.0.1:${toString s.localPort}";
      interval = "1m";
      conditions = ["[CONNECTED] == true"];
    })
    (lib.filterAttrs (name: s: name != "gatus" && s.localPort != null) services);

  # The path a browser takes: DNS name -> Caddy -> (Authelia) -> service, with
  # a real certificate. This is the path that actually breaks -- e.g. when
  # Caddy cannot obtain a certificate, every local check above stays green.
  vhostEndpoints =
    lib.mapAttrsToList (name: s: {
      name = "${name} (${s.hostname})";
      inherit alerts;
      group = "Via Caddy";
      url = "https://${s.hostname}";
      interval = "2m";
      conditions = [
        # Behind forward_auth an anonymous request is redirected to the portal,
        # which answers 200; anything below 500 means the proxy chain is alive.
        "[STATUS] < 500"
        "[CERTIFICATE_EXPIRATION] > 168h"
      ];
    })
    (lib.filterAttrs (_: s: s.hostname != null) services);

  # The second way in: the host's tailnet name, served by Caddy with a
  # certificate from tailscaled and no Authelia. It exists so that a broken
  # munkie.dk zone does not lock everyone out, so it is watched separately.
  tailnetEndpoints =
    lib.mapAttrsToList (name: s: {
      name = "${name} (tailnet :${toString s.tailnetPort})";
      inherit alerts;
      group = "Via Tailscale";
      url = "https://${toString config.my.tailnet.hostname}:${toString s.tailnetPort}";
      interval = "2m";
      conditions = [
        "[STATUS] < 500"
        "[CERTIFICATE_EXPIRATION] > 168h"
      ];
    })
    (lib.filterAttrs (_: s: s.tailnetPort != null) services);

  # Native services that listen locally but are not declared in my.services:
  # ebusd opens its command port on loopback, and glances owns its port via
  # openFirewall instead of my.services. Both ports come from their NixOS
  # options, not from a guessed literal.
  #
  # matterjs-server is not listed: it runs on host networking, its listening
  # ports are not verified in this repo, and docs/TODO.md deliberately leaves
  # its exposure undecided.
  extraEndpoints =
    lib.optional config.services.ebusd.enable {
      name = "ebusd";
      inherit alerts;
      group = "Local";
      url = "tcp://127.0.0.1:${toString config.services.ebusd.port}";
      interval = "1m";
      conditions = ["[CONNECTED] == true"];
    }
    ++ lib.optional (config.services.glances.enable or false) {
      name = "glances";
      inherit alerts;
      group = "Local";
      url = "tcp://127.0.0.1:${toString config.services.glances.port}";
      interval = "1m";
      conditions = ["[CONNECTED] == true"];
    };

  vhosts = lib.filter (h: h != null) (lib.mapAttrsToList (_: s: s.hostname) services);
in {
  options.my.gatus.ntfy = {
    enable = lib.mkEnableOption ''
      ntfy alerts from Gatus. Requires the agenix secret
      secrets/services/gatus-env.age to exist (and to be rekeyed), containing
      one line: NTFY_TOPIC=<a long random topic name>
    '';

    url = lib.mkOption {
      type = lib.types.str;
      default = "https://ntfy.sh";
      description = "ntfy server to publish alerts to.";
    };
  };

  config = lib.mkMerge [
    {
      services.gatus = {
        enable = true;

        # This translates directly into the Gatus config.yaml
        settings = {
          endpoints = localEndpoints ++ extraEndpoints ++ vhostEndpoints ++ tailnetEndpoints;
          web.port = 8080;
        };
      };

      # The vhost names have no public DNS record; clients resolve them through
      # the LAN/tailnet resolver. The server must reach its own Caddy for the
      # vhost checks regardless of which resolver it happens to use.
      networking.hosts."127.0.0.1" = vhosts;

      # Exposure (firewall) is declared by the host via my.services.
    }

    (lib.mkIf cfg.ntfy.enable {
      # The topic name is the only thing protecting an ntfy.sh topic, so it is a
      # secret. Gatus expands ''${NTFY_TOPIC} from its environment.
      age.secrets.gatus-env = {
        rekeyFile = ../../secrets/services/gatus-env.age;
        mode = "0400";
      };

      services.gatus = {
        environmentFile = config.age.secrets.gatus-env.path;
        settings.alerting.ntfy = {
          inherit (cfg.ntfy) url;
          topic = "\${NTFY_TOPIC}";
          priority = 4;
        };
      };
    })
  ];
}
