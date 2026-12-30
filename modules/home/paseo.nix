{
  pkgs,
  inputs,
  lib,
  osConfig,
  config,
  ...
}: let
  paseo = inputs.paseo.packages.${pkgs.stdenv.hostPlatform.system}.default;
in
  lib.mkIf osConfig.my.user.paseo.enable {
    # `nix run github:getpaseo/paseo` re-resolves upstream HEAD on every
    # invocation, so using it as a login command means a network fetch and
    # sometimes a multi-minute rebuild before the daemon is up. The flake input
    # pins a revision instead, and the same store path is shared with `nix run`.
    # Paseo's plugin installer acquires/checks npm plugins with `npm` from the
    # daemon's PATH; Paseo bundles Node for itself, but not npm.
    # `gh` is needed by scheduled and interactive agents that inspect GitHub
    # pull requests and CI runs. It is not part of developer.nix on headless
    # hosts because that module is gated on my.desktop.enable.
    # The provider CLIs are part of the daemon's runtime too: the desktop
    # installs them through home.nix/developer.nix, but a headless host with
    # Paseo enabled needs the same binaries or every session fails with
    # "provider unavailable". Install them here so both hosts get the exact
    # same providers Paseo is configured to use.
    home.packages = [paseo pkgs.nodejs_22 pkgs.gh pkgs.claude-code pkgs.opencode];

    # A user service rather than `my.user.autostart`: autostart entries are
    # launched once by the session with no supervision, while the daemon is
    # long-lived and should be restarted when it crashes. `default.target` makes
    # it start at login without requiring a graphical session, which is also
    # what a headless host using the relay would need.
    systemd.user.services.paseo = {
      Unit = {
        Description = "Paseo daemon for AI coding agents";
        After = ["network.target"];
      };

      Service = {
        # Paseo keeps agents, worktrees and its database under $PASEO_HOME.
        # ~/.paseo is on the persistent home mount, not the tmpfs root, so the
        # daemon survives reboots without an extra preservation rule.
        # The listen address and host allowlist default to loopback; hosts that
        # need direct LAN/Tailscale access opt in via my.user.paseo.
        Environment =
          [
            "PASEO_HOME=${config.home.homeDirectory}/.paseo"
            "PASEO_LISTEN=${osConfig.my.user.paseo.listen}"
          ]
          ++ lib.optional (osConfig.my.user.paseo.hostnames != [])
          "PASEO_HOSTNAMES=${lib.concatStringsSep "," osConfig.my.user.paseo.hostnames}";
        # `paseo daemon run` exits 0 when it finds an already-running daemon
        # instead of taking ownership of it. If that daemon was started outside
        # systemd (a manual SSH session, for example), systemd marks the unit
        # inactive and the stale process keeps serving the old binary forever;
        # later package updates then never take effect. Stop any stray daemon
        # first, then run the supervisor directly so systemd owns the process
        # and the ExecStart path/revision change on deploy restarts it.
        ExecStartPre = "-${paseo}/bin/paseo daemon stop --force";
        ExecStart = "${paseo}/bin/paseo-server";
        Restart = "on-failure";
        RestartSec = 5;
        # The supervisor handles SIGTERM with a 10s grace period (the same
        # values upstream's NixOS module uses).
        KillSignal = "SIGTERM";
        TimeoutStopSec = 15;
      };

      Install.WantedBy = ["default.target"];
    };
  }
