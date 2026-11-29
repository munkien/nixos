{
  lib,
  config,
  ...
}: let
  cfg = config.my.containers;
in {
  # Podman host-level settings that the quadlet module does not provide.
  #
  # This module replaces what `arion.nix` used to set as a side effect of
  # bringing in arion. The containers themselves are now declared via
  # `virtualisation.quadlet.containers.*` (see frigate.nix and friends), which
  # enables podman and installs the generated systemd units on its own. What is
  # left here is only the parts quadlet-nix has no opinion about.
  #
  # Kept separate from any one service so a host that declares no containers
  # can still import it, and so removing a service never silently drops the
  # container runtime settings.
  config = {
    virtualisation = {
      docker.enable = false;

      podman = {
        enable = true;
        # Podman's docker-compatible socket. Used by tooling (and by arion
        # before the quadlet migration) that speaks the Docker API.
        dockerSocket.enable = true;
      };
    };

    # Poll registry tags so `podman auto-update` has something to act on. The
    # timer itself is declared by quadlet-nix via `virtualisation.quadlet.autoUpdate`;
    # this only sets the per-container opt-in default.
    virtualisation.quadlet.autoUpdate = {
      enable = true;
      calendar = "daily";
    };

    # quadlet-nix's generated timer sets only OnCalendar, so a run missed while
    # the host was off is skipped rather than fired on next boot. arion's timer
    # set Persistent = true and the behaviour is worth keeping: an unattended
    # server is exactly the case where a boot can straddle the window.
    systemd.timers.podman-auto-update.timerConfig.Persistent = true;

    # Grant the interactive user container access, if the host declares one.
    # Deliberately keyed off `my.containers.user` rather than a hardcoded name:
    # a host with no interactive account (e.g. a kiosk) must still evaluate.
    users.extraUsers = lib.optionalAttrs (cfg.user != null) {
      ${cfg.user}.extraGroups = ["podman" "docker"];
    };

    # Container images and layers are state, not configuration. Without this
    # they vanish on a stateless-root host and every container re-pulls on boot.
    preservation.preserveAt."/persist" = {
      directories = [
        "/var/lib/containers"
      ];
    };
  };
}
