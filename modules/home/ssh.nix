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
  services.ssh-agent = {
    enable = true;
    defaultMaximumIdentityLifetime = 3600;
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

  home.activation.loadSSHKeys =
    lib.mkIf (
      (sshKeyAutoLoad.enable or false) && (sshKeyAutoLoad.keys or "") != ""
    ) ''
      if [ -n "''${SSH_AUTH_SOCK:-}" ] && [ -S "$SSH_AUTH_SOCK" ]; then
        for key in ${sshKeyAutoLoad.keys}; do
          # Expand leading ~ if configured
          key="''${key/#\~/$HOME}"
          if [ -f "$key" ]; then
            run ssh-add "$key" 2>/dev/null || true
          fi
        done
      fi
    '';

  # Keep GPG agent for GPG signing only so it does not hijack SSH_AUTH_SOCK
  services.gpg-agent = {
    enable = true;
    enableSshSupport = false;
  };
}
