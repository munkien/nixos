# SSH key auto-loading

`my.sshKeyAutoLoad` loads passphrase-protected SSH keys into the user's
`ssh-agent` at graphical login, so `ssh-add` does not have to be run by hand.

It is enabled on **pc-anders only**. It is deliberately not enabled on
`server-home-1`: that host is headless, so there is no graphical session in
which the passphrase prompt could appear (see the comment in
`hosts/server-home-1/default.nix`).

## Configuration

The option is declared in `modules/nixos/profile.nix` and consumed by
`modules/home/ssh.nix`. Both are imported automatically; a host only sets the
option (`hosts/pc-anders/default.nix`):

```nix
my.sshKeyAutoLoad = {
  enable = true;
  keys = "~/.ssh/id_ed25519";
};
```

`keys` is a space-separated list of private key paths; a leading `~` is
expanded to the user's home. Setting `keys` alone is enough to turn the feature
on.

## How it works

- `services.ssh-agent` runs as a user service. Identities expire after 24 hours
  (`defaultMaximumIdentityLifetime = 86400`).
- The user service `ssh-add-keys` is started with `graphical-session.target`.
  It runs `ssh-add` for every listed key that is not already in the agent, and
  the passphrase is asked for in a `ksshaskpass` dialog. It has to wait for the
  graphical session: a Home Manager activation hook or a Plasma `env` script
  runs before a dialog can be shown.
- The timer `ssh-add-keys.timer` runs the same script 2 minutes after the user
  manager starts and then every 12 hours, so a key is re-added (with a new
  prompt) before the agent expires it rather than SSH failing mid-task.
- `gpg-agent` is enabled for GPG only (`enableSshSupport = false`), so it does
  not take over `SSH_AUTH_SOCK`.
- `~/.ssh/config` is written as a real `0600` file (not a store symlink) with
  `AddKeysToAgent yes`.

## Checking that it works

```bash
ssh-add -l                                   # lists the key's fingerprint
systemctl --user status ssh-agent ssh-add-keys.service
systemctl --user list-timers ssh-add-keys.timer
journalctl --user -u ssh-add-keys.service    # "addKeys: ..." lines on failure
```

If `ssh-add -l` says `The agent has no identities`, start the service by hand
from inside the graphical session and answer the dialog:

```bash
systemctl --user start ssh-add-keys.service
```
