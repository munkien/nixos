{ config, pkgs, lib, inputs, ... }:

# Home Manager configuration for Quadlet-Nix users
{
  options = {
    virtualisation.quadlet.users.homeuser = lib.mkOption {
      default = {};
      description = "Home user quadlet configuration";
      type = lib.types.attrs;
    };
  };

  config = lib.mkIf (config.virtualisation.quadlet.enable && config.users.users.homeuser) {
    # Enable Podman in Home Manager
    services.podman = {
      enable = true;
      autoPrune.enable = true;
      
      # Default network for containers
      networks.default.settings.dns_enabled = true;
    };

    # Define pod configuration
    systemd.user.services.pod-manage = {
      Description = "Manage Podman pods and containers";
      Type = "oneshot";
      ExecStartPre = "${pkgs.podman}/bin/podman pod start -a ${config.virtualisation.quadlet.enable ? "default-pod" : ""}";
      ExecStop = "${pkgs.podman}/bin/podman pod stop -a ${config.virtualisation.quadlet.enable ? "default-pod" : ""}";
    };

    # Home Manager users section (will be customized per user)
    home-manager.users.homeuser = { pkgs, config, ... }: {
      programs.home-manager.enable = true;

      services.podman.containers = {
        # Example: Web server container
        web = {
          image = "nginx:latest";
          autoStart = true;
        };

        # Example: Database container
        database = {
          image = "postgres:16";
          autoStart = true;
        };
      };

      # Quadlet user configuration
      virtualisation.quadlet.users.homeuser = {
        description = "Home user container configuration";
        containerConfig.Image = "nginx:latest";
        extraPodmanArgs = [ "--cpus=1" "--memory=512M" ];
      };
    };
  };
}
