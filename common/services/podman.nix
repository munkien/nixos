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
        # The Podman API socket is rootful (root-equivalent); keep no
        # docker-compatible symlink and grant group access only on hosts that
        # explicitly declare `my.containers.user`.
        dockerSocket.enable = false;
      };
    };

    # Podman auto-update is intentionally off: images are pinned by version tag
    # and digest in common/services/quadlet-defaults.nix, and updates happen by
    # bumping those pins in Nix. A daily registry pull would defeat the pinning.

    # Grant the interactive user container access, if the host declares one.
    # Deliberately keyed off `my.containers.user` rather than a hardcoded name:
    # a host with no interactive account (e.g. a kiosk) must still evaluate.
    users.extraUsers = lib.optionalAttrs (cfg.user != null) {
      ${cfg.user}.extraGroups = ["podman"];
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
