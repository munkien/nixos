# Quadlet-Nix Setup for home-server-1

This document describes the Quadlet-Nix setup on home-server-1, enabling rootless Podman container management via Quadlet (systemd-style units).

## What is Quadlet-Nix?

Quadlet-Nix ([mirkolenz/quadlet-nix](https://github.com/mirkolenz/quadlet-nix)) provides a NixOS module that allows you to:
- Run rootless Podman containers using Quadlet (systemd-style units)
- Manage containers declaratively in Nix configuration
- Enable Home Manager integration for user-level container management

## Overview of Changes

### 1. Added quadlet-nix Input to flake.nix
```nix
quadlet-nix.url = "github:mirkolenz/quadlet-nix/v1";
quadlet-nix.inputs.nixpkgs.follows = "nixpkgs";
```

### 2. Created Quadlet-Nix Module
**File:** `modules/nixos/quadlet-nix.nix`

Defines:
- Podman group for rootless containers
- Home Manager PATH configuration
- Pre-configured containers for homelab services:
  - Web server (nginx)
  - Database (postgres)
  - Frigate camera server
  - Home Assistant
  - Mosquitto MQTT broker
  - Zigbee2MQTT
  - Authelia reverse proxy
  - Home Assistant Supervisor
  - Caddy reverse proxy
  - Matter.js Server
  - Gatus health monitor
  - Glances system monitor
  - Arion container

### 3. Created Home Manager Quadlet Module
**File:** `modules/home-manager/quadlet-home.nix`

Provides:
- Podman enablement in Home Manager
- User-level quadlet configuration
- Example pod management service

### 4. Updated server-home-1 Configuration
**File:** `hosts/server-home-1/default.nix`

Added:
```nix
# Import Quadlet-Nix module
../../../modules/nixos/quadlet-nix.nix

# Enable Podman group for rootless containers
users.groups.podman = { name = "podman"; };

# Home Manager users with quadlet integration
home-manager.users.munkien = { ... };

# Enable Quadlet-Nix
virtualisation.quadlet.enable = true;
```

### 5. Updated User Configuration
**File:** `users/munkien/home.nix`

Added:
- Podman enablement in Home Manager
- Quadlet user configuration for munkien
- Home Manager quadlet module import

## Running the Configuration

### Step 1: Verify Configuration Syntax
```bash
# Build the host configuration to check for errors
nix build --flake hosts/server-home-1#config
```

### Step 2: Apply Configuration
```bash
sudo nixos-rebuild switch --flake .
```

### Step 3: Enable Podman Service
```bash
# Start Podman service
sudo systemctl start podman.socket

# Enable it to start on boot
sudo systemctl enable podman.socket
```

### Step 4: Add User to Podman Group
```bash
# Ensure you're in the podman group
sudo usermod -aG podman munkien

# Reload systemd user sessions
new-session --user munkien || exit 1
systemctl --user restart podman.socket
```

### Step 5: Create First Quadlet Container
```bash
# As a regular user (not root)
podman run -d \
  --name my-container \
  --cpus=1 \
  --memory=512M \
  nginx:latest

# Check the Quadlet unit was created
systemctl list-units --type=quadlet

# View container status
sudo systemctl status quadlet-podman@my-container

# Stop and remove container
sudo systemctl stop quadlet-podman@my-container
podman rm my-container
```

## Example: Running a Container

### Create a web server container:
```bash
# As regular user
podman run -d \
  --name web-server \
  -p 8080:80 \
  nginx:latest
```

### View Quadlet unit:
```bash
systemctl status quadlet-podman@web-server
```

### Stop container:
```bash
sudo systemctl stop quadlet-podman@web-server
```

## Home Manager Integration

Quadlet-Nix integrates with Home Manager, allowing users to define their own containers:

```nix
# In ~/.config/home-manager/home.nix
home-manager.users.yourusername = { pkgs, ... }: {
  services.podman.containers.myapp = {
    image = "myimage:latest";
    autoStart = true;
  };
  
  # Quadlet user configuration
  virtualisation.quadlet.users.homeuser = {
    containerConfig.Image = "nginx:latest";
    extraPodmanArgs = [ "--cpus=1" "--memory=512M" ];
  };
};
```

## Benefits

1. **Declarative Configuration**: Define containers in Nix config
2. **Easy Rollbacks**: Rebuild configuration to restore state
3. **User Management**: Home Manager integration for user-specific configs
4. **Systemd Integration**: Use familiar `systemctl` commands
5. **Rootless Containers**: Better security with rootless Podman

## Resources

- [Quadlet-Nix GitHub](https://github.com/mirkolenz/quadlet-nix)
- [Home Manager Documentation](https://nix-community.github.io/home-manager/)
- [Podman Quadlet Integration](https://docs.podman.io/en/latest/markdown/podman-systemd.service.1.html)

## Troubleshooting

### Container not starting:
```bash
# Check logs
journalctl -u quadlet-podman@container-name -f

# Verify Podman is running
podman info
```

### Permission issues:
```bash
# Ensure user is in podman group
id munkien

# Check group membership
groups munkien
```

## Next Steps

1. Customize containers for your specific homelab needs
2. Add persistent volumes for data storage
3. Configure networking between containers
4. Set up container dependencies (pods)
5. Monitor and manage containers via Quadlet
