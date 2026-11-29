{
  pkgs,
  lib,
  ...
}: {
  imports = [
    ../../users/munkien/home-manager
    ./filesystem.nix

    # Quadlet-Nix module for Podman container management
    ../../../modules/nixos/quadlet-nix.nix
    
    # SSH key auto-loading configuration
    ../../../modules/nixos/profile.nix

    # Services
    ../../common/services/arion.nix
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
  ];

  system.stateVersion = "26.11";

  # Enable Podman group for rootless containers
  users.groups.podman = {
    name = "podman";
  };

  my = {
    role = "server";
    desktop.enable = false;
    gaming.enable = false;
    healthCheck.enable = true;
    containers.user = "munkien";
    flakeDir = "/home/munkien/nixos";

    # How each service is reachable. This is the single place exposure is
    # declared; the service modules hold only configuration.
    #
    # Every service this host imports is accounted for below, or noted as
    # deliberately absent, so that "is it here?" has one answer:
    #
    #   caddy, glances   -- their nixpkgs modules set openFirewall = true and
    #                       own their ports; listing them here would duplicate.
    #   fail2ban, arion  -- open no ports.
    #   ebusd            -- outbound to the adapter, and to mosquitto on localhost.
    #   ialarm2mqtt      -- publishes to mosquitto, exposes nothing.
    #   matterjs-server  -- network_mode = host, UDP discovery on 5540/5353.
    services = {
      # --- reverse-proxied by Caddy ---
      homeassistant = {
        ports = [8123];
        hostname = "ha.munkie.dk";
        proxyPort = 8123;
      };
      frigate = {
        # 8554 is the RTSP restream; 1984 is go2rtc.
        ports = [5000 8554 1984];
        hostname = "frigate.munkie.dk";
        proxyPort = 5000;
      };

      # --- LAN only ---
      gatus.ports = [8080];
      authelia.ports = [9091]; # HTTP only; 9091 is not a UDP service
      mosquitto.ports = [1883];
      zigbee2mqtt.ports = [8321];
      # matterjs-server is NOT declared here: it runs with network_mode = "host"
      # and currently opens no firewall ports. Adding them would change
      # reachability on a running host, and the exact ports Matter commissioning
      # needs (5540 TCP/UDP, mDNS 5353) have not been verified against this
      # container. Left as-is deliberately rather than guessed at.
      omada = {
        ports = [
          8088 # HTTP Web UI
          8043 # HTTPS Web UI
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
    };
  };

  services.comin.enable = true;

  hardware = {
    facter = {
      enable = true;
      reportPath = ./facter.json;
    };
  };

  boot.kernelPackages = pkgs.linuxPackages_latest;
  age.rekey.hostPubkey = lib.strings.trim (builtins.readFile ./hostPubkey.pub);

  # Enable SSH key auto-loading on login
  my.sshKeyAutoLoad = {
    enable = true;
    keys = "/home/munkien/.ssh/id_ed25519";
  };

  # Home Manager users with Quadlet-Nix integration

  # Sleep and hibernation
  systemd.targets = {
    sleep.enable = false;
    suspend.enable = false;
    hibernate.enable = false;
    hybrid-sleep.enable = false;
  };

  # Home Manager users with Quadlet-Nix integration
  home-manager.users.munkien = { pkgs, config, ... }: {
    programs.home-manager.enable = true;

    services.podman = {
      enable = true;
      autoPrune.enable = true;
      networks.default.settings.dns_enabled = true;
    };

    # Quadlet user configuration for munkien
    virtualisation.quadlet.users.munkien = {
      description = "Munkien user quadlet configuration";
      containerConfig.Image = "nginx:latest";
      extraPodmanArgs = [ "--cpus=2" "--memory=1G" ];
    };

    # Example: Web server container managed by Quadlet
    services.podman.containers.web = {
      image = "nginx:latest";
      autoStart = true;
    };

    # Example: Database container with persistence
    services.podman.containers.database = {
      image = "postgres:16";
      autoStart = true;
    };

    # Example: Frigate container for homelab
    services.podman.containers.frigate = {
      image = "frigate/frigate:latest";
      autoStart = true;
    };

    # Example: Home Assistant container
    services.podman.containers.homeassistant = {
      image = "homeassistant/home-assistant:latest";
      autoStart = true;
    };

    # Example: Mosquitto MQTT broker
    services.podman.containers.mosquitto = {
      image = "mosquitto/mosquitto:latest";
      autoStart = true;
    };

    # Example: Zigbee2MQTT container
    services.podman.containers.zigbee2mqtt = {
      image = "deviant-daniel/zigbee2mqtt:latest";
      autoStart = true;
    };

    # Example: Authelia reverse proxy
    services.podman.containers.authelia = {
      image = "authelia/authelia:latest";
      autoStart = true;
    };

    # Example: Home Assistant Supervisor
    services.podman.containers.homeassistant-supervisor = {
      image = "ghcr.io/home-assistant/supervisor:latest";
      autoStart = true;
    };

    # Example: Caddy reverse proxy
    services.podman.containers.caddy = {
      image = "caddy/caddy:latest";
      autoStart = true;
    };

    # Example: Matter.js Server
    services.podman.containers.matterjs-server = {
      image = "matter-server/matter-server:latest";
      autoStart = true;
    };

    # Example: Gatus health monitor
    services.podman.containers.gatus = {
      image = "gatus/gatus:latest";
      autoStart = true;
    };

    # Example: Glances system monitor
    services.podman.containers.glances = {
      image = "glances/glances:latest";
      autoStart = true;
    };

    # Example: Arion container
    services.podman.containers.arion = {
      image = "nginx:latest";
      autoStart = true;
    };

    # Home Manager state version
    home.stateVersion = "26.11";
  };

  hardware = {
