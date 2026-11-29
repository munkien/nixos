{lib, ...}: let
  # The SSH client config contents, kept here as the single source of truth.
  # Previous shape used programs.ssh.settings, which Home Manager realises as a
  # symlink into /nix/store. Those targets are root-owned mode 0444, and git
  # hard-fails on them:
  #
  #   Bad owner or permissions on $HOME/.ssh/config
  #   fatal: Could not read from remote repository.
  #
  # That breaks public HTTPS clones too -- git parses ~/.ssh/config at startup
  # regardless of transport -- which is what killed `uv`/`pip` installing
  # triton-kernels from a git URL in the Unsloth Studio setup step.
  #
  # So the file is written as a real, user-owned copy (mode 0600) by
  # home.activation below, rather than linked into the store. It stays
  # declarative and reproducible; only the *realisation mechanism* changes.
  sshConfig = ''
    Host *
      AddKeysToAgent yes

    Host github.com
      User git
      IdentityFile ~/.ssh/id_ed25519
      IdentitiesOnly yes
  '';

  # SSH key auto-loading configuration from host profile
  sshKeyAutoLoad = osConfig.my.sshKeyAutoLoad || {};
in {
  # NOTE: programs.ssh.enable is intentionally NOT used. It is what pulls in the
  # store-symlinked config. The agent is unaffected -- it comes from
  # services.ssh-agent below, which is a systemd user unit and independent.
  
  # Enable SSH agent with automatic key loading
  services.ssh-agent = {
    enable = true;
    # Set default lifetime to 1 hour (3600 seconds)
    defaultMaximumIdentityLifetime = 3600;
    
    # Automatically load SSH keys on login
    autoCaching = true;
  };

  # Materialise ~/.ssh/config as a real owned file instead of a store symlink.
  # Runs after writeBoundary so it lands after home.file link creation, and
  # replaces any pre-existing symlink left by the old programs.ssh setup.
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
      run install -m 0600 -D /dev/stdin "$ssh_config" <<'SSHCFG_EOF'
    ${sshConfig}
    SSHCFG_EOF
    fi
  '';

  # Auto-load SSH keys on login using systemd user service
  # This activation script runs each time the user logs in
  home.activation.loadSSHKeys = lib.mkIf (sshKeyAutoLoad.enable && sshKeyAutoLoad.keys != "") ''
    set -e
    
    # Ensure .ssh directory exists
    mkdir -p ~/.ssh
    
    # Load each specified key with ssh-add
    for key in ${sshKeyAutoLoad.keys}; do
      if [ -f "$key" ]; then
        run ssh-add "$key" 2>/dev/null || true
      fi
    done
    
    # Also add any keys from ~/.ssh/ that aren't already loaded
    if [ -d ~/.ssh/authorized_keys ]; then
      run ssh-add -A 2>/dev/null || true
    fi
  '';

  # Enable gnupg agent with SSH support for automatic key loading
  services.gnupg.agent = {
    enable = true;
    enableSSHSupport = true;
    allowSshAgentForwarding = true;
  };

  # Materialise ~/.ssh/config as a real owned file instead of a store symlink.
  # Runs after writeBoundary so it lands after home.file link creation, and
  # replaces any pre-existing symlink left by the old programs.ssh setup.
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
      run install -m 0600 -D /dev/stdin "$ssh_config" <<'SSHCFG_EOF'
    ${sshConfig}
    SSHCFG_EOF
    fi
  '';
}
