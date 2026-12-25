{
  pkgs,
  lib,
  inputs,
  ...
}: {
  imports = [
    ../../users/munkien
    ./filesystem.nix

    # Quadlet: declares Podman containers as systemd units. This module is the
    # declaration surface for `virtualisation.quadlet`; the containers
    # themselves live in common/services/*.nix.
    inputs.quadlet-nix.nixosModules.quadlet

    # Services
    ../../common/services/podman.nix
    ../../common/services/quadlet-boot-order.nix
    ../../common/services/quadlet-networks.nix
    ../../common/services/caddy.nix
    ../../common/services/fail2ban.nix
    ../../common/services/frigate.nix
    ../../common/services/glances.nix
    ../../common/services/omada.nix
    ../../common/services/homeassistant.nix
    ../../common/services/authelia.nix
    ../../common/services/mosquitto.nix
    ../../common/services/ebusd.nix
    ../../common/services/zigbee2mqtt.nix
    ../../common/services/ialarm2mqtt.nix
    ../../common/services/matterjs-server.nix
    ../../common/services/gatus.nix
    ../../common/services/backup.nix
  ];

  system.stateVersion = "26.11";

  my = {
    role = "server";
    desktop.enable = false;
    gaming.enable = false;
    flakeDir = "/home/munkien/nixos";

    # Run the Paseo daemon as a user service (defined in modules/home/paseo.nix).
    # The server is headless, so no login session opens at boot; linger below
    # starts the user manager at boot and keeps it running without a login.
    # Loopback only, with no firewall opening: the daemon has no password, so
    # anything that can reach the port can run agents as munkien. Remote clients
    # go through the Paseo relay or an SSH tunnel.
    user.paseo = {
      enable = true;
      listen = "127.0.0.1:6767";
    };

    # How each service is reachable. This is the single place exposure is
    # declared; the service modules hold only configuration.
    #
    # Every service this host imports is accounted for below, or noted as
    # deliberately absent, so that "is it here?" has one answer:
    #
    #   caddy           -- its nixpkgs module sets openFirewall = true and
    #                       owns its ports; listing it here would duplicate.
    #   fail2ban, podman  -- open no ports.
    #   ebusd            -- outbound to the adapter, and to mosquitto on localhost.
    #   ialarm2mqtt      -- publishes to mosquitto, exposes nothing.
    #   matterjs-server  -- network = host, UDP discovery on 5540/5353.
    # This host's MagicDNS name. Services with a `tailnetPort` below are also
    # served here, straight over Tailscale, with a certificate from tailscaled:
    # no munkie.dk DNS, no Cloudflare challenge and no Authelia on that path.
    # If the node is renamed in the Tailscale admin console, change it here too.
    tailnet.hostname = "server-home-1-8.tail38426.ts.net";

    services = {
      # --- reverse-proxied by Caddy, protected by Authelia 2FA ---
      # No `ports`: these are not opened in the firewall. Caddy reaches the
      # service on loopback (HA shares the host netns; Frigate's container
      # ports are published on 127.0.0.1).
      homeassistant = {
        hostname = "ha.munkie.dk";
        proxyPort = 8123;
        tailnetPort = 18123;
      };
      frigate = {
        hostname = "frigate.munkie.dk";
        proxyPort = 5000;
        tailnetPort = 15000;
      };

      # The Authelia portal is itself proxied by Caddy, but must not be
      # behind forward_auth or the login page would redirect to itself.
      authelia = {
        hostname = "authelia.munkie.dk";
        proxyPort = 9091;
        forwardAuth = false;
      };

      # Zigbee2MQTT's frontend binds to loopback and is proxied by Caddy behind
      # Authelia, instead of being an unauthenticated LAN port.
      zigbee2mqtt = {
        hostname = "z2m.munkie.dk";
        proxyPort = 8321;
        tailnetPort = 18321;
      };

      # The Glances web UI binds to loopback and is proxied by Caddy behind
      # Authelia instead of being an unauthenticated LAN port.
      glances = {
        hostname = "glances.munkie.dk";
        proxyPort = 61208;
      };

      # Gatus is proxied by Caddy behind Authelia instead of being an open port.
      gatus = {
        hostname = "gatus.munkie.dk";
        proxyPort = 8080;
      };

      # Omada's web UI is HTTPS-only (self-signed), so proxy over HTTPS. Its
      # controller/device and guest-portal ports stay direct firewall openings.
      omada = {
        hostname = "omada.munkie.dk";
        proxyPort = 8043;
        proxyHttps = true;
        ports = [
          8843 # Guest Portal HTTPS
          29811 # Management / Discovery
          29812 # Adoption / Management
          29813 # Firmware Upgrade
          29814 # Management
          29815 # Device Mgmt
          29816 # Device Mgmt
          29817 # Device Mgmt
        ];
        udpPorts = [
          29810 # Device Discovery
        ];
      };

      # --- direct firewall openings that are not web UIs ---
      mosquitto.ports = [1883];
      # matterjs-server is NOT declared here: it runs with network_mode = "host"
      # and currently opens no firewall ports. Adding them would change
      # reachability on a running host, and the exact ports Matter commissioning
      # needs (5540 TCP/UDP, mDNS 5353) have not been verified against this
      # container. Left as-is deliberately rather than guessed at.
    };
  };

  services.comin.enable = true;

  # The server holds the home's credentials and is reachable over Tailscale
  # SSH, so anything that can run as munkien should not be root for free.
  # pc-anders keeps passwordless sudo so local scripts and agents still work.
  security.sudo.wheelNeedsPassword = true;

  # This host has no persistent @home subvolume: /home is on the tmpfs root.
  # Preserve the whole home directory so /home/munkien IS /persist/home/munkien
  # (preservation bind-mounts the latter onto the former), instead of keeping
  # only a few subdirectories in a separate /persist tree.
  preservation.preserveAt."/persist" = {
    directories = [
      {
        directory = "/home/munkien";
        user = "munkien";
        group = "users";
        mode = "0700";
      }
    ];
  };

  # Keep the systemd user manager alive without a login session, so the Paseo
  # user service starts at boot instead of waiting for an SSH login.
  users.users.munkien.linger = true;

  hardware = {
    facter = {
      enable = true;
      reportPath = ./facter.json;
    };
  };

  boot.kernelPackages = pkgs.linuxPackages_latest;
  age.rekey.hostPubkey = lib.strings.trim (builtins.readFile ./hostPubkey.pub);

  # `my.sshKeyAutoLoad` is intentionally not enabled: this host is headless, so
  # there is no graphical session for ksshaskpass to prompt for the passphrase.

  # Sleep and hibernation
  systemd.targets = {
    sleep.enable = false;
    suspend.enable = false;
    hibernate.enable = false;
    hybrid-sleep.enable = false;
  };
}
