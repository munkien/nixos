{
  lib,
  pkgs,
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

  # Setting `keys` is enough to turn the feature on. Requiring `enable` as well
  # meant a host that only set `keys` silently got nothing -- which is exactly
  # what happened on pc-anders: server-home-1 opted in explicitly, pc-anders set
  # no `my.sshKeyAutoLoad` at all, so the plasma script below was never written
  # and the login prompt never appeared.
  sshKeyAutoLoadEnabled =
    (sshKeyAutoLoad.enable or false)
    || (sshKeyAutoLoad.keys or "") != "";

  keyList = lib.filter (k: k != "") (lib.splitString " " (sshKeyAutoLoad.keys or ""));

  # One script, shared by the Plasma login hook and the re-add timer, so the two
  # cannot drift apart. `-l` lists loaded fingerprints; a key whose fingerprint
  # is already in the agent is skipped, so the timer is a no-op while the agent
  # is healthy and a re-prompt only happens once the key has expired.
  addKeysScript = ''
    # Added by modules/home/ssh.nix.
    for key in ${lib.concatStringsSep " " keyList}; do
      key="''${key/#\~/$HOME}"
      if [ ! -f "$key" ]; then
        echo "addKeys: no such key: $key" >&2
        continue
      fi
      fp="$(ssh-keygen -lf "$key" 2>/dev/null | awk '{print $2}')"
      if [ -n "$fp" ] && ssh-add -l 2>/dev/null | grep -qF "$fp"; then
        continue
      fi
      # ksshaskpass shows the dialog; SSH_ASKPASS_REQUIRE=force makes ssh-add
      # use it even when a tty is present.
      SSH_ASKPASS_REQUIRE=force ssh-add "$key" < /dev/null || \
        echo "addKeys: failed to load $key" >&2
    done
  '';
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
  # A ~/.config/plasma-workspace/env/*.sh hook was tried next and is no better:
  # Plasma sources those BEFORE the compositor starts, so ksshaskpass found no
  # display and aborted on every login (SIGABRT coredump in Qt's
  # init_platform); the key only arrived 2 minutes later via the timer.
  #
  # So the service below is pulled in by graphical-session.target instead. By
  # then Plasma has imported WAYLAND_DISPLAY/DISPLAY into the user manager and
  # the dialog can appear. The script skips keys already in the agent, so a
  # re-login inside the 24h lifetime does not prompt again.
  #
  # The timer re-runs the same idempotent script every 12h, refreshing the key
  # before `defaultMaximumIdentityLifetime` (86400s) expires it -- a machine
  # left suspended across the deadline, an uptime past 24h -- so the dialog
  # appears then rather than ssh failing mid-task.
  systemd.user.services.ssh-add-keys = lib.mkIf sshKeyAutoLoadEnabled {
    Unit = {
      Description = "Load passphrase-protected SSH keys into the agent";
      # Wait for the agent socket, and for a graphical session so ksshaskpass
      # has a portal to talk to.
      After = ["ssh-agent.service" "graphical-session.target"];
      Wants = ["ssh-agent.service"];
      PartOf = [];
    };
    Service = {
      Type = "oneshot";
      # DISPLAY/WAYLAND_DISPLAY come from the user manager's environment,
      # which Plasma populates at session start.
      Environment = ["SSH_AUTH_SOCK=%t/ssh-agent"];
      ExecStart = "${pkgs.writeShellScript "ssh-add-keys" addKeysScript}";
    };
    Install.WantedBy = ["graphical-session.target"];
  };

  systemd.user.timers.ssh-add-keys = lib.mkIf sshKeyAutoLoadEnabled {
    Unit.Description = "Refresh SSH keys before the agent expires them";
    Timer = {
      OnStartupSec = "2min";
      OnUnitActiveSec = "12h";
      Unit = "ssh-add-keys.service";
    };
    Install.WantedBy = ["timers.target"];
  };

  # Keep GPG agent for GPG signing only so it does not hijack SSH_AUTH_SOCK
  services.gpg-agent = {
    enable = true;
    enableSshSupport = false;
  };
}
