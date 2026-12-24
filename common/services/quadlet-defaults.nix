# Shared defaults for the home-infra quadlet containers.
#
# This is deliberately a plain helper, not a NixOS module: containers live in
# an `attrsOf submodule`, which has no wildcard hook a module could use to add
# per-container defaults without rebuilding the attribute set. Each container
# service imports this file and passes its declaration through `mkContainer`.
#
# Image pinning policy: every container image is pinned to an explicit version
# tag *and* a digest (repo:tag@sha256:...). Auto-update is intentionally not
# used: a floating tag with daily auto-pull is how an unreviewed upstream
# release — or a moved tag — ends up running as root on the host. Bumping an
# image is a deliberate Nix change with CI and review. Update the tag and
# digest together with:
#   skopeo inspect docker://<repo>:<tag> | jq -r .Digest
# For multi-arch images that is the manifest-list digest podman resolves.
{
  mkContainer = {
    containerConfig,
    unitConfig ? {},
    serviceConfig ? {},
    after ? [],
    wants ? after,
  }: {
    containerConfig =
      {
        # Rootful podman already defaults to journald, but pin it explicitly so
        # container logs stay in journald rather than container-local JSON
        # files (which would land in preserved /var/lib/containers state).
        logDriver = "journald";
        # Containers run as root in their namespace; this stops a setuid binary
        # inside the image from gaining more privileges than the container
        # already has, without restricting capabilities or devices.
        noNewPrivileges = true;
      }
      // (
        if containerConfig ? healthCmd
        then {
          healthInterval = "30s";
          healthTimeout = "5s";
          healthRetries = 3;
          healthStartPeriod = "2m";
          # Kill an unhealthy container so systemd's Restart=always brings it
          # back. Services with a slow startup override healthStartPeriod.
          healthOnFailure = "kill";
        }
        else {}
      )
      // containerConfig;

    # arion wired every container behind network-online.target; quadlet adds
    # no ordering, so a container that needs DNS or the network at start could
    # race it on a fast boot. `after`/`wants` carry service-specific additions
    # such as `mosquitto.service`.
    unitConfig =
      unitConfig
      // {
        After = ["network-online.target"] ++ after ++ (unitConfig.After or []);
        Wants = ["network-online.target"] ++ wants ++ (unitConfig.Wants or []);
      };

    # quadlet-nix also defaults these, but keeping the restart policy in one
    # fleet-owned place means an upstream default change cannot silently alter
    # how every container restarts.
    serviceConfig =
      {
        Restart = "always";
        TimeoutStartSec = 900;
      }
      // serviceConfig;
  };
}
