{
  lib,
  config,
  ...
}: let
  cfg = config.my.services;
  tailnet = config.my.tailnet;

  # Services that also get a listener on this host's tailnet name.
  tailnetServices = lib.filterAttrs (_: s: s.tailnetPort != null) cfg;
  tailnetPorts = lib.mapAttrsToList (_: s: s.tailnetPort) tailnetServices;
  # Every port a service binds or publishes on the host; Caddy cannot share one.
  takenPorts = lib.concatMap (s: s.ports ++ lib.optional (s.proxyPort != null) s.proxyPort) (lib.attrValues cfg);

  # Caddy upstream for a service, optionally over HTTPS with certificate
  # verification disabled (for local UIs that only speak HTTPS with a
  # self-signed certificate, such as the Omada controller).
  proxyUpstream = s: "${
    if s.proxyHttps
    then "https"
    else "http"
  }://127.0.0.1:${toString s.localPort}";
  proxyTlsBlock = s:
    lib.optionalString s.proxyHttps " {\n  transport http {\n    tls_insecure_skip_verify\n  }\n}";

  # One declaration per service: which ports are directly reachable, and
  # (optionally) which public hostname should reverse-proxy to it.
  serviceType = lib.types.submodule ({config, ...}: {
    options = {
      ports = lib.mkOption {
        type = lib.types.listOf lib.types.port;
        default = [];
        description = ''
          Ports to open directly in the firewall. For a service using
          network_mode = "host", these are the ports the process itself binds.
          For a bridged container, list the host side of each published port.
          Proxy-backed services leave this empty: their target is `proxyPort`,
          bound to loopback, and only Caddy is reachable from outside the host.
        '';
      };

      udpPorts = lib.mkOption {
        type = lib.types.listOf lib.types.port;
        default = [];
        description = "Ports to open in the firewall for UDP.";
      };

      hostname = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "ha.munkie.dk";
        description = ''
          Public hostname. When set, a Caddy virtual host is generated that
          reverse-proxies to 127.0.0.1:<proxyPort> (or the first of `ports`).
          Protected by Authelia forward_auth unless `forwardAuth = false`.
          Requires caddy to be imported by the host.
        '';
      };

      proxyPort = lib.mkOption {
        type = lib.types.nullOr lib.types.port;
        default = null;
        description = ''
          Port the reverse proxy should target, when it differs from the
          service's own port. Used by bridged containers, whose built-in port
          is published to a different host port.
        '';
      };

      proxyHttps = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Reverse-proxy to the service over HTTPS instead of HTTP, skipping
          upstream certificate verification. For local UIs that only offer
          HTTPS with a self-signed certificate.
        '';
      };

      forwardAuth = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Put the generated Caddy virtual host behind Authelia forward_auth.
          Only the Authelia portal itself sets this to false: protecting its
          own vhost would redirect the login page back to itself.
        '';
      };

      tailnetPort = lib.mkOption {
        type = lib.types.nullOr lib.types.port;
        default = null;
        example = 18123;
        description = ''
          Also serve this service at https://<my.tailnet.hostname>:<tailnetPort>,
          with a certificate Caddy fetches from the local Tailscale daemon.
          This path depends on neither the public DNS zone nor its ACME DNS
          challenge, so it keeps working when those are broken.

          There is NO Authelia in front of it: being a member of the tailnet
          is the access control. The port is opened on tailscale0 only.
        '';
      };

      localPort = lib.mkOption {
        type = lib.types.nullOr lib.types.port;
        readOnly = true;
        default =
          if config.proxyPort != null
          then config.proxyPort
          else if config.ports != []
          then builtins.head config.ports
          else null;
        defaultText = lib.literalExpression "proxyPort, else the first of ports, else null";
        description = ''
          The port this service answers on from the host itself: its proxy
          target if it has one, otherwise the first port it opens. Derived, not
          set. This is what another service on the same host reads instead of
          repeating the port as a literal (ADR-0002, decision 4).
        '';
      };
    };
  });

  # Authelia's port is declared in my.services like every other exposure.
  # Fall back to its conventional port when evaluating without an authelia
  # declaration (where no vhost should be using forward_auth anyway).
  autheliaPort = let
    authelia = cfg.authelia or null;
  in
    if authelia != null && authelia.proxyPort != null
    then authelia.proxyPort
    else if authelia != null && authelia.ports != []
    then builtins.head authelia.ports
    else 9091;
in {
  options.my.tailnet.hostname = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    example = "server-home-1.tail0123.ts.net";
    description = ''
      This host's full MagicDNS name, as `tailscale status` shows it. Tailscale
      only issues a certificate for the name the node actually has, which is
      assigned by the control plane (and gets a numeric suffix when the name is
      taken), so it is written down here rather than derived from the hostname.
      Required by `my.services.<name>.tailnetPort`.
    '';
  };

  options.my.services = lib.mkOption {
    type = lib.types.attrsOf serviceType;
    default = {};
    description = ''
      Services to expose on this host, keyed by service name. Declaring an entry
      is what makes a service reachable: a name here with no matching module
      still opens its ports, which is deliberate — the point is that exposure
      lives in one place instead of being scattered across service modules.
    '';
    example = {
      mosquitto.ports = [1883];
      homeassistant = {
        ports = [8123];
        hostname = "ha.munkie.dk";
        proxyPort = 8123;
      };
    };
  };

  config = {
    # A vhost with nothing to proxy to used to die on `head []` with no
    # explanation. Fail at evaluation with a message that names the service.
    assertions =
      lib.mapAttrsToList (name: s: {
        assertion = s.hostname == null || s.proxyPort != null || s.ports != [];
        message = ''
          my.services.${name}.hostname is set but there is no port to proxy to.
          Set `proxyPort` (if the container publishes a different host port) or
          `ports` (if it uses network_mode = "host").
        '';
      })
      cfg
      ++ lib.mapAttrsToList (name: s: {
        assertion = tailnet.hostname != null && s.localPort != null;
        message = ''
          my.services.${name}.tailnetPort is set, which needs my.tailnet.hostname
          (this host's MagicDNS name) and a port to proxy to (`proxyPort` or `ports`).
        '';
      })
      tailnetServices
      ++ [
        {
          assertion = lib.allUnique tailnetPorts;
          message = ''
            Two my.services entries share a tailnetPort. They are all served on
            one name, so the port is what tells them apart.
          '';
        }
        {
          assertion = lib.all (p: !(lib.elem p takenPorts)) tailnetPorts;
          message = ''
            A my.services tailnetPort equals a port a service already uses on
            this host (`ports` or `proxyPort`). Caddy listens on tailnetPort on
            every address, so it has to be a free port.
          '';
        }
      ]
      ++ lib.optional (lib.any (s: s.hostname != null && s.forwardAuth) (lib.attrValues cfg)) {
        assertion = cfg ? authelia && cfg.authelia.hostname != null;
        message = ''
          A my.services hostname requests Authelia forward_auth, but
          my.services.authelia is not declared with a hostname. Declare the
          Authelia portal so forward_auth has a login portal to redirect to.
        '';
      };

    networking.firewall = {
      allowedTCPPorts = lib.concatMap (s: s.ports) (lib.attrValues cfg);
      allowedUDPPorts = lib.concatMap (s: s.udpPorts) (lib.attrValues cfg);

      # Tailnet-only Caddy listeners do not get a global firewall opening.
      interfaces.tailscale0.allowedTCPPorts = tailnetPorts;
    };

    # tailscaled hands certificates for its own name only to root and to this
    # user. Caddy asks for one by itself for any *.ts.net site.
    services.tailscale.permitCertUid =
      lib.mkIf (tailnetServices != {}) config.services.caddy.user;

    services.caddy.virtualHosts = lib.mkMerge (
      lib.mapAttrsToList (
        _name: s:
          lib.optionalAttrs (s.hostname != null) {
            ${s.hostname} = {
              extraConfig = let
                forwardAuth = lib.optionalString s.forwardAuth ''
                  forward_auth 127.0.0.1:${toString autheliaPort} {
                    uri /api/authz/forward-auth
                    copy_headers Remote-User Remote-Groups Remote-Name Remote-Email
                  }
                '';
              in ''
                ${forwardAuth}reverse_proxy ${proxyUpstream s}${proxyTlsBlock s}
              '';
            };
          }
          // lib.optionalAttrs (s.tailnetPort != null) {
            # No forward_auth; see the tailnetPort option.
            "https://${toString tailnet.hostname}:${toString s.tailnetPort}".extraConfig = ''
              reverse_proxy ${proxyUpstream s}${proxyTlsBlock s}
            '';
          }
      )
      cfg
    );
  };
}
