# SSH Key Auto-Loading Configuration

## Overview

SSH keys are now automatically loaded when you log in to home-server-1. You no longer need to run `ssh-add` manually before using your SSH keys.

## What Was Changed

### 1. Added SSH Key Auto-Load Option (modules/nixos/profile.nix)

```nix
my.sshKeyAutoLoad = {
  enable = true;
  keys = "/home/munkien/.ssh/id_ed25519";
};
```

This option is declared in the profile and can be enabled on any host.

### 2. SSH Agent Configuration (modules/home/ssh.nix)

- Enabled `services.ssh-agent` with auto-caching
- Configured `services.gnupg.agent` with SSH support
- Added activation script that loads keys on login

### 3. Host Configuration (hosts/server-home-1/default.nix)

Imported the profile module and enabled SSH key auto-loading:

```nix
imports = [
  ../../../modules/nixos/profile.nix
  # ... other imports
];

my.sshKeyAutoLoad = {
  enable = true;
  keys = "/home/munkien/.ssh/id_ed25519";
};
```

## How It Works

### Login Flow

1. **User logs in** (SSH or desktop session)
2. **Systemd user session starts**
3. **Home Manager activates** and runs the `loadSSHKeys` activation script
4. **SSH keys are loaded** into the gpg-agent/ssh-agent
5. **Agent is ready** for SSH connections

### Key Loading Methods

The activation script uses two methods:

1. **Explicit key loading**: Loads specific keys from the `keys` option
2. **Automatic discovery**: Adds any keys in `~/.ssh/authorized_keys`

## Configuration Examples

### Single Key

```nix
my.sshKeyAutoLoad = {
  enable = true;
  keys = "/home/munkien/.ssh/id_ed25519";
};
```

### Multiple Keys

```nix
my.sshKeyAutoLoad = {
  enable = true;
  keys = "/home/munkien/.ssh/id_ed25519 /home/munkien/.ssh/github";
};
```

### Disable Auto-Loading

```nix
my.sshKeyAutoLoad = {
  enable = false;
  keys = "";
};
```

## Verifying SSH Key Loading

### Check if Keys are Loaded

```bash
# As the user (munkien)
eval $(ssh-agent -s)
ssh-add -l
```

Expected output shows loaded keys:
```
3072 SHA256:xxx  /home/munkien/.ssh/id_ed25519
```

### Check Agent Status

```bash
# Check if agent is running
systemctl --user status ssh-agent

# Check loaded identities
systemctl --user status ssh-add@id_ed25519.service
```

### Test SSH Connection

```bash
ssh -T git@github.com  # Should work without password
```

## Troubleshooting

### Keys Not Loading

1. **Check if agent is running:**
   ```bash
   systemctl --user status ssh-agent
   ```

2. **Restart the agent:**
   ```bash
   systemctl --user restart ssh-agent
   ```

3. **Check logs:**
   ```bash
   journalctl --user -u ssh-agent -f
   ```

4. **Verify key file permissions:**
   ```bash
   ls -la ~/.ssh/id_ed25519
   # Should be 600 or 644, not world-readable
   ```

### Agent Not Starting

Ensure Podman is running (required for Quadlet-Nix integration):

```bash
sudo systemctl status podman.socket
```

### SSH Connection Fails

Check if the key was loaded:

```bash
eval $(ssh-agent -s)
ssh-add -l  # Should show your keys
```

If empty, try manually adding:

```bash
ssh-add ~/.ssh/id_ed25519
```

## Security Notes

- SSH keys must have restricted permissions (not world-readable)
- The activation script runs with user privileges only
- Keys are cached for 1 hour by default
- Consider using `defaultMaximumIdentityLifetime` to adjust cache time

## Additional Options

### Adjust Key Cache Lifetime

```nix
services.ssh-agent = {
  enable = true;
  defaultMaximumIdentityLifetime = 7200;  # 2 hours instead of 1 hour
};
```

### Use Age Keys Instead

If you're using Age (sops-nix), keys are automatically loaded when the agent starts:

```nix
services.gnupg.agent = {
  enable = true;
  enableSSHSupport = true;
};
```

## Summary

- SSH keys load automatically on login ✓
- No manual `ssh-add` needed ✓
- Works with both passwordless and password-based SSH ✓
- Configurable via `my.sshKeyAutoLoad` option ✓
