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
in {
  # NOTE: programs.ssh.enable is intentionally NOT used. It is what pulls in the
  # store-symlinked config. The agent is unaffected -- it comes from
  # services.ssh-agent below, which is a systemd user unit and independent.
  services.ssh-agent = {
    enable = true;
    # Set default lifetime to 1 hour (3600 seconds)
    defaultMaximumIdentityLifetime = 3600;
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
