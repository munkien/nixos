{
  # Same shape as every other service: the container mounts /var/lib/<name> and
  # preservation binds /persist/var/lib/<name> over it. The volume used to point
  # at /persist/var/lib/matterjs directly, so the data is already where the bind
  # expects it. Podman does not create a missing bind source, hence the `d`.
  preservation.preserveAt."/persist".directories = ["/var/lib/matterjs"];
  systemd.tmpfiles.rules = ["d /var/lib/matterjs 0755 root root -"];

  virtualisation.quadlet.containers.matterjs-server = {
    containerConfig = {
      image = "ghcr.io/matter-js/matterjs-server:stable";
      # Floating tag: opt in to the podman auto-update timer so it does not
      # silently drift (see common/services/podman.nix).
      autoUpdate = "registry";
      name = "matterjs-server";

      volumes = [
        "/var/lib/matterjs:/data"
      ];

      # Was arion's `network_mode = "host"`.
      networks = ["host"];
    };
    # arion wired every container behind network-online.target; quadlet adds no
    # ordering. Restored explicitly.
    unitConfig = {
      After = ["network-online.target"];
      Wants = ["network-online.target"];
    };
  };
}
