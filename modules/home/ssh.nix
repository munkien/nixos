{
  lib,
  osConfig ? {},
  ...
}: let
  sshConfig = ''
    Host *
      AddKeysToAgent yes

    Host github.com
      User git
      IdentityFile ~/.ssh/id_ed25519
      IdentitiesOnly yes
  '';

  sshKeyAutoLoad =
    osConfig.my.sshKeyAutoLoad or {
      enable = false;
      keys = "";
    };
in {
  # NOTE: programs.ssh.enable is intentionally NOT used so ~/.ssh/config stays
  # a real 0600 user-owned file rather than a 0444 /nix/store symlink.
  # 3600 was the original value and it did not do what it looked like it did:
  # it expires every identity an hour after ssh-add, and nothing re-adds them.
  # `home.activation.loadSSHKeys` below only runs on home-manager activation
  # (login or a rebuild), so once the hour passed the agent held no keys at all
  # for the rest of the session:
  #
  #   $ ssh-add -l
  #   The agent has no identities.
  #
  # That surfaced as intermittent `Permission denied (publickey)` -- failures
  # that looked like a server-side auth problem but were the local agent having
  # silently emptied itself, which also made the symptom appear "fixed" after
  # any rebuild re-ran the activation hook.
  #
  # 24h keeps the security property (an agent socket left behind on a shared
  # machine still goes stale) without expiring keys in the middle of a working
  # day. Raise this rather than dropping it if the expiry is ever wanted gone.
  services.ssh-agent = {
    enable = true;
    defaultMaximumIdentityLifetime = 86400;
  };

  home.activation.sshConfigRealFile = lib.hm.dag.entryAfter ["writeBoundary"] ''
        ssh_config="$HOME/.ssh/config"

        if [ -L "$ssh_config" ]; then
          run rm -f "$ssh_config"
        fi

        if ! $DRY_RUN_CMD cmp -s - "$ssh_config" 2>/dev/null <<'SSHCFG_EOF'
    ${sshConfig}
    SSHCFG_EOF
        then
          run mkdir -p -m 0700 "$HOME/.ssh"
          run install -m 0600 /dev/stdin "$ssh_config" <<'SSHCFG_EOF'
    ${sshConfig}
    SSHCFG_EOF
        fi
  '';

  # The key is passphrase-protected, so loading it requires a PROMPT -- and a
  # home-manager activation hook has no terminal and no session bus, so it can
  # never answer one. That is the second half of why the agent sat empty:
  # ssh-add was being run where ksshaskpass is unable to appear, and its
  # failure was hidden by `2>/dev/null || true`.
  #
  # Plasma reads ~/.config/plasma-workspace/env/*.sh at session start, inside
  # the graphical session, where ksshaskpass and the portal are both live. That
  # is the only context in which a passphrase dialog can actually be shown.
  #
  # Skipped when the agent already holds a key, so a re-login inside the 24h
  # lifetime does not prompt again.
  home.file.".config/plasma-workspace/env/ssh-add.sh" =
    lib.mkIf (
      (sshKeyAutoLoad.enable or false) && (sshKeyAutoLoad.keys or "") != ""
    ) {
      executable = true;
      text = ''
        # Added by modules/home/ssh.nix. Runs at Plasma session start.
        for key in ${sshKeyAutoLoad.keys}; do
          key="''${key/#\~/$HOME}"
          if [ ! -f "$key" ]; then
            echo "sshKeyAutoLoad: no such key: $key" >&2
            continue
          fi
          # Already loaded? Then do not prompt again.
          if ssh-add -l 2>/dev/null | grep -qF "$(ssh-keygen -lf "$key" 2>/dev/null | awk '{print $2}')"; then
            continue
          fi
          # ksshaskpass shows the dialog; SSH_ASKPASS_REQUIRE=force makes ssh-add
          # use it even though a tty may be present.
          SSH_ASKPASS_REQUIRE=force ssh-add "$key" < /dev/null || \
            echo "sshKeyAutoLoad: failed to load $key" >&2
        done
      '';
    };

  # Keep GPG agent for GPG signing only so it does not hijack SSH_AUTH_SOCK
  services.gpg-agent = {
    enable = true;
    enableSshSupport = false;
  };
}
