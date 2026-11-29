# Quadlet-Nix Data Directory Setup

## Overview

Quadlet-Nix manages the container runtime, but you need to create host directories and configure volume mappings for persistent data. This document explains how to set up data persistence matching your existing Arion paths.

## Data Directory Structure

Create these directories on your host:

```bash
# Create main data directory
sudo mkdir -p /data

# Create subdirectories for each service's data
sudo mkdir -p /data/{frigate,homeassistant,matter}

# For frigate: config and media
sudo mkdir -p /data/frigate/{config,media}

# For Home Assistant: config and supervisor data
sudo mkdir -p /data/hass/{config,supervisor}

# For Matter.js Server: data
sudo mkdir -p /data/matter

# Optional: Other services (if you add them later)
sudo mkdir -p /data/{mosquitto,zigbee2mqtt,authelia,postgres}
```

## Volume Mappings Summary

| Service | Arion Path | Quadlet-Nix Source | Container Mount |
|---------|-----------|-------------------|-----------------|
| Frigate config | `/var/lib/frigate/config` | `/data/frigate/config` | `:/config` (ro) |
| Frigate media | `/media/frigate` | `/data/frigate/media` | `:/media/frigate` |
| Home Assistant config | `/persist/var/lib/homeassistant` | `/data/hass/config` | `:/config` |
| HA Supervisor | `/persist/var/lib/homeassistant/supervisor` | `/data/hass/supervisor` | `:/var/lib/` |
| Matter.js data | `/persist/var/lib/matterjs` | `/data/matter` | `:/data` |
| Mosquitto | `/var/lib/mosquitto` | `/data/mosquitto` | `:/data` |
| Zigbee2MQTT | `/var/lib/zigbee2mqtt` | `/data/zigbee2mqtt` | `:/data` |
| Authelia | `/var/lib/authelia` | `/data/authelia` | `:/config` |

## Migration Steps

### Step 1: Create Data Directories

```bash
# Create the directory structure
sudo mkdir -p /data/{frigate,homeassistant,matter}
sudo mkdir -p /data/frigate/{config,media}
sudo mkdir -p /data/hass/{config,supervisor}
sudo mkdir -p /data/matter
sudo chown -R $(whoami) /data
```

### Step 2: Copy Existing Data (if migrating from Arion)

If you're moving existing data from Arion/Podman to Quadlet-Nix:

```bash
# Frigate config
cp -r /var/lib/frigate/config/* /data/frigate/config/

# Frigate media recordings
cp -r /media/frigate/* /data/frigate/media/

# Home Assistant config
cp -r /persist/var/lib/homeassistant/* /data/hass/config/

# HA Supervisor data
cp -r /persist/var/lib/homeassistant/supervisor/* /data/hass/supervisor/

# Matter.js data
cp -r /persist/var/lib/matterjs/* /data/matter/
```

### Step 3: Update Quadlet Configuration

The quadlet-nix.nix module now has volume configurations mapped to these paths. The configuration file is at:
`modules/nixos/quadlet-nix.nix`

Example configuration for Frigate:
```nix
virtualisation.quadlet.containers.frigate = {
  ...
  volumes.frigate-config.volumeConfig = {
    Driver = "local";
    Source = "/data/frigate/config";
  };
  volumes.frigate-media.volumeConfig = {
    Driver = "local";
    Source = "/data/frigate/media";
  };
  ...
};
```

### Step 4: Rebuild the System

```bash
# Test the configuration first
nix build --flake hosts/server-home-1#config

# Apply the changes
sudo nixos-rebuild switch --flake .
```

### Step 5: Start Podman and Containers

```bash
# Enable and start Podman
sudo systemctl enable podman.socket
sudo systemctl start podman.socket

# Add user to podman group
sudo usermod -aG podman munkien
new-session --user munkien || exit 1
systemctl --user restart podman.socket

# Start your containers (they should auto-start with Quadlet)
podman ps
```

## Important Notes

### Read-Only Config Mounts

Frigate's config is typically mounted read-only in Arion. If you're using the same pattern:
- Copy existing configs to `/data/frigate/config/`
- Ensure the quadlet-nix.nix has `:ro` for config files (the current configuration does this)

### Permissions

Ensure proper ownership after copying data:

```bash
# Set correct ownership
sudo chown -R $(whoami):$(id -gn) /data/frigate/config/
sudo chown -R $(whoami):$(id -gn) /data/hass/config/
sudo chown -R $(whoami):$(id -gn) /data/matter/
```

### Data Persistence

- **Data in `/data/` persists across reboots** ✓
- **Quadlet-Nix manages the container lifecycle** ✓
- **Container restarts won't lose data** when volumes are configured ✓

## Verification

After setup, verify your containers have access to the correct data:

```bash
# Check that pods exist
sudo podman pod ps

# Check container health
podman ps

# View logs (useful for troubleshooting)
podman logs <container-name>
```

## Troubleshooting

### Data Not Persisting

1. **Check volume mapping**: Ensure the `Source` path in quadlet-nix.nix matches your actual directory
2. **Verify ownership**: Run `ls -la /data/frigate/config/` to check permissions
3. **Rebuild configuration**: After changes, run `sudo nixos-rebuild switch --flake .`

### Containers Not Starting

```bash
# Check Podman is running
podman info

# Check Quadlet units
sudo systemctl list-units --type=quadlet

# View logs
journalctl -u quadlet-podman@container-name -f
```

## Summary

- **Quadlet-Nix manages containers** ✓
- **You manage data directories at `/data/`** ✗
- **Volume mappings are in quadlet-nix.nix** ✓
- **Data persists across reboots when volumes configured** ✓

The configuration now uses paths that match your existing Arion setup, making migration straightforward.
