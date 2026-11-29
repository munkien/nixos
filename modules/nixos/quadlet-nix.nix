{ config, pkgs, lib, inputs, ... }:

# Configure Quadlet-Nix for running rootless Podman containers using Quadlet (systemd-style units)
{
  options = {
    virtualisation.quadlet = {
      enable = lib.mkEnableOption "enable quadlet-nix for managing Podman containers";

      users = lib.mkOptions {
        default = {};
        description = "Define users who can run rootless Podman containers via Quadlet";
        type = lib.types.attrs;
      };

      images = {
        nginx = lib.mkOption {
          default = null;
          description = "Default nginx image for quadlet-nix";
          type = lib.types.nullOr lib.types.package;
        };
      };
    };
  };

  config = lib.mkIf config.virtualisation.quadlet.enable {
    # Enable Home Manager for quadlet-nix integration
    environment.systemPackages = with pkgs; [
      podman
    ];

    # Create podman group for rootless containers
    users.groups.podman = {
      name = "podman";
    };

    # Systemd configuration for Home Manager PATH
    systemd.user.extraConfig = ''
      DefaultEnvironment="PATH=/run/current-system/sw/bin:/run/wrappers/bin:${lib.makeBinPath [ pkgs.bash ]}"
    '';

    # Define Quadlet users for container management
    virtualisation.quadlet.users = {
      homeuser = {
        description = "Home user quadlet configuration";
        containerConfig = {
          Image = "nginx:latest";  # Default image, can be overridden per-container
        };
        extraPodmanArgs = [
          "--cpus=1"
          "--memory=512M"
        ];
      };

      munkien = {
        description = "Munkien user quadlet configuration for homelab";
        containerConfig = {
          Image = "nginx:latest";
        };
        extraPodmanArgs = [
          "--cpus=2"
          "--memory=1G"
        ];
      };
    };

    # Example: Define a web server container (customize for your needs)
    virtualisation.quadlet.containers.web = {
      description = "Web server container";
      containerConfig.Image = config.virtualisation.quadlet.images.nginx.ref // (_ // { latest = true; });
      
      # Podman arguments for this container
      extraPodmanArgs = [
        "--cpus=1"
        "--memory=512M"
      ];
    };

    # Example: Database container with volume persistence
    virtualisation.quadlet.containers.database = {
      description = "Database container with data persistence";
      containerConfig.Image = "postgres:16";
      
      # Volume configuration for persistent storage (using /data/postgres like Arion)
      volumes.database-data.volumeConfig = {
        Driver = "local";
        Source = "/data/postgres";
      };
      
      extraPodmanArgs = [
        "--cpus=2"
        "--memory=1G"
      ];
    };

    # Frigate container - uses /var/lib/frigate/config and /media/frigate like Arion
    virtualisation.quadlet.containers.frigate = {
      description = "Frigate camera server";
      containerConfig.Image = "frigate/frigate:latest";
      
      # Persistent storage for frigate config (bind-mounted from store)
      volumes.frigate-config.volumeConfig = {
        Driver = "local";
        Source = "/data/frigate/config";
      };
      
      # Media directory for recordings (like /media/frigate in Arion)
      volumes.frigate-media.volumeConfig = {
        Driver = "local";
        Source = "/data/frigate/media";
      };
      
      extraPodmanArgs = [
        "--cpus=4"
        "--memory=2G"
      ];
    };

    # Home Assistant container - uses /persist/var/lib/homeassistant:/config like Arion
    virtualisation.quadlet.containers.homeassistant = {
      description = "Home Assistant instance";
      containerConfig.Image = "homeassistant/home-assistant:latest";
      
      # Persistent storage for HA config (maps to /persist/var/lib/homeassistant in Arion)
      volumes.ha-config.volumeConfig = {
        Driver = "local";
        Source = "/data/hass/config";
      };
      
      extraPodmanArgs = [
        "--cpus=2"
        "--memory=1G"
      ];
    };

    # Mosquitto broker container - uses /var/lib/mosquitto like Arion
    virtualisation.quadlet.containers.mosquitto = {
      description = "Mosquitto MQTT broker";
      containerConfig.Image = "mosquitto/mosquitto:latest";
      
      # Persistent storage (maps to /var/lib/mosquitto in Arion)
      volumes.mosquitto-data.volumeConfig = {
        Driver = "local";
        Source = "/data/mosquitto";
      };
      
      extraPodmanArgs = [
        "--cpus=1"
        "--memory=512M"
      ];
    };

    # Zigbee2MQTT container - uses /var/lib/zigbee2mqtt like Arion
    virtualisation.quadlet.containers.zigbee2mqtt = {
      description = "Zigbee2MQTT bridge";
      containerConfig.Image = "deviant-daniel/zigbee2mqtt:latest";
      
      # Persistent storage (maps to /var/lib/zigbee2mqtt in Arion)
      volumes.zigbee2mqtt-data.volumeConfig = {
        Driver = "local";
        Source = "/data/zigbee2mqtt";
      };
      
      extraPodmanArgs = [
        "--cpus=1"
        "--memory=512M"
      ];
    };

    # Authelia container - uses /var/lib/authelia:/config like Arion
    virtualisation.quadlet.containers.authelia = {
      description = "Authelia reverse proxy authentication";
      containerConfig.Image = "authelia/authelia:latest";
      
      # Persistent storage (maps to /var/lib/authelia in Arion)
      volumes.authelia-data.volumeConfig = {
        Driver = "local";
        Source = "/data/authelia";
      };
      
      extraPodmanArgs = [
        "--cpus=1"
        "--memory=512M"
      ];
    };

    # Home Assistant Supervisor container - uses /persist/var/lib/homeassistant/supervisor like Arion
    virtualisation.quadlet.containers.homeassistant-supervisor = {
      description = "Home Assistant Supervisor";
      containerConfig.Image = "ghcr.io/home-assistant/supervisor:latest";
      
      # Persistent storage (maps to /persist/var/lib/homeassistant/supervisor in Arion)
      volumes.ha-super-volume.volumeConfig = {
        Driver = "local";
        Source = "/data/hass/supervisor";
      };
      
      extraPodmanArgs = [
        "--cpus=2"
        "--memory=1G"
      ];
    };

    # Caddy reverse proxy container - no persistent storage needed
    virtualisation.quadlet.containers.caddy = {
      description = "Caddy reverse proxy";
      containerConfig.Image = "caddy/caddy:latest";
      
      extraPodmanArgs = [
        "--cpus=1"
        "--memory=512M"
      ];
    };

    # Matter.js Server container - uses /persist/var/lib/matterjs:/data like Arion
    virtualisation.quadlet.containers.matterjs-server = {
      description = "Matter.js server for Matter protocol";
      containerConfig.Image = "matter-server/matter-server:latest";
      
      # Persistent storage (maps to /persist/var/lib/matterjs in Arion)
      volumes.matter-data.volumeConfig = {
        Driver = "local";
        Source = "/data/matter";
      };
      
      extraPodmanArgs = [
        "--cpus=1"
        "--memory=512M"
      ];
    };

    # Gatus monitoring container - no persistent storage needed
    virtualisation.quadlet.containers.gatus = {
      description = "Gatus health check monitor";
      containerConfig.Image = "gatus/gatus:latest";
      
      extraPodmanArgs = [
        "--cpus=1"
        "--memory=512M"
      ];
    };

    # Glances monitoring container - no persistent storage needed
    virtualisation.quadlet.containers.glances = {
      description = "Glances system monitor";
      containerConfig.Image = "glances/glances:latest";
      
      extraPodmanArgs = [
        "--cpus=1"
        "--memory=512M"
      ];
    };

    # Arion-style container (generic web server) - no persistent storage needed
    virtualisation.quadlet.containers.arion = {
      description = "Arion web server container";
      containerConfig.Image = "nginx:latest";
      
      extraPodmanArgs = [
        "--cpus=1"
        "--memory=512M"
      ];
    };

  };
}
