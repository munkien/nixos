{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.virtualisation.quadlet;

  # Every declared quadlet object, matching quadlet-nix's internal
  # `getAllObjects`. Each carries `ref` (filename) and `_configText` (body).
  allObjects = builtins.concatLists (
    map lib.attrValues [
      cfg.builds
      cfg.containers
      cfg.images
      cfg.kubes
      cfg.networks
      cfg.pods
      cfg.volumes
    ]
  );

  # The unit files rendered into a single store path.
  quadletUnits = pkgs.linkFarm "quadlet-systemd-units" (
    map (unit: {
      name = unit.ref;
      path = pkgs.writeText "${unit.ref}.quadlet" unit._configText;
    })
    allObjects
  );
in {
  # ---------------------------------------------------------------------------
  # Why this module exists
  # ---------------------------------------------------------------------------
  # server-home-1 has a tmpfs `/`, so NixOS materialises `/etc` from a *service*
  # during activation. systemd runs its generators before any service, and
  # systemd.generator(7) is explicit that they run "before unit files are
  # loaded". podman's generator therefore read /etc/containers/systemd/, found
  # it empty, and produced no units. quadlet-nix's `systemd.packages` symlinks
  # point at /run/systemd/generator/<name>.service, which never existed, and
  # every container unit reported as `bad`:
  #
  #   authelia.service     bad    ignored
  #   frigate.service      bad    ignored
  #
  # Latent rather than newly broken: arion started containers as ordinary
  # `systemd.services`, which never consult a generator.
  #
  # ---------------------------------------------------------------------------
  # The fix
  # ---------------------------------------------------------------------------
  # The generator honours `QUADLET_UNIT_DIRS`. Verified directly against the
  # binary:
  #
  #   QUADLET_UNIT_DIRS=/tmp/units podman-system-generator /tmp/out
  #   -> /tmp/out/test.service  (valid unit, ExecStart=podman run ...)
  #
  # and the same invocation without the variable produced nothing.
  #
  # Setting it is what NixOS's `systemd.generatorEnvironment` is for. NixOS
  # serialises that option into `generator-environment.json` in the store and
  # installs `/etc/systemd/system-environment-generators/env-generator`, which
  # exports those variables before any system generator runs. The value lives in
  # the store, so this works on a tmpfs root with no /etc dependency, no initrd
  # change, and no effect on NSS.
  #
  # Approaches that do NOT work, recorded so they are not retried:
  #
  #   - `systemd.mounts` for /etc/containers/systemd: mount units are themselves
  #     unit files, and generators run before unit files are loaded.
  #   - `fileSystems` + neededForBoot: infinite recursion, as `fileSystems` feeds
  #     `boot.supportedFilesystems`, which quadlet-nix reads.
  #   - `system.etc.overlay`: does work for this, but rewrites /etc assembly at
  #     boot and broke user lookup on this host (`sudo: you do not exist in the
  #     passwd database`). Reverted in a7c051e. Too broad a hammer for this job.
  config = lib.mkIf (allObjects != []) {
    systemd.generatorEnvironment.QUADLET_UNIT_DIRS = "${quadletUnits}";
  };
}
