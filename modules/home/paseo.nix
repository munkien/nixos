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
    home.packages = [paseo pkgs.nodejs_22 pkgs.gh];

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
        # `paseo daemon run` is upstream's foreground deployment command. Unlike
        # invoking paseo-server directly, it notices a daemon that is already
        # running (for example one the desktop app spawned) and exits 0 instead
        # of failing the PID lock, which would put the unit into a restart loop.
        ExecStart = "${paseo}/bin/paseo daemon run";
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
