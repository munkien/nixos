# Quadlet containers on server-home-1

How the home-infra containers are declared. This replaces two earlier documents
(a previous `QUADLET-NIX-SETUP.md` in the repo root and
`QUADLET-NIX-DATA-SETUP.md`), which described a module layout
(`modules/nixos/quadlet-nix.nix`, `virtualisation.quadlet.users.<name>`) and an
upstream fork (`mirkolenz/quadlet-nix`) that this repo never used. They also
proposed relocating service data to `/data/...`, which is not what happened:
no service data was moved.

## Upstream

[`SEIAROTg/quadlet-nix`](https://github.com/SEIAROTg/quadlet-nix), pinned in
`flake-parts/default.nix`. It has no `nixpkgs` input, so there is no
`inputs.nixpkgs.follows` to set.

Provides two modules, `nixosModules.quadlet` and `homeManagerModules.quadlet`.
Only the NixOS module is used. It is imported by `hosts/server-home-1/default.nix`.

## What quadlet owns, and what it does not

Importing the module does **not** enable podman on its own — it installs the
generated systemd units for whatever is declared under `virtualisation.quadlet`
and enables podman as a consequence (`mkIf (cfg.enable || anyObjectsDeclared)`).

These podman-level settings are *not* provided by quadlet-nix and live in
`common/services/podman.nix` instead:

- `virtualisation.podman.dockerSocket.enable` (off by default; the rootful
  socket is root-equivalent)
- adding `my.containers.user` to the `podman` group
- preserving `/var/lib/containers` (images/layers are state, not config)

Podman auto-update is provided by `virtualisation.quadlet.autoUpdate` but is
intentionally **off**: images are pinned by tag and digest (see "Image pinning
policy" below), so a scheduled registry pull would defeat the pin.

## Where a container is declared

Each service owns its own container, in `common/services/<service>.nix`. The
declaration surface is:

```nix
let
  quadlet = import ./quadlet-defaults.nix;
in {
  virtualisation.quadlet.containers.<unit-name> = quadlet.mkContainer {
    # podman flags (image, volumes, ports, env, ...) nest under containerConfig
    containerConfig = {
      image = "ghcr.io/example/thing:1.2.3@sha256:<64 hex>";
      name = "thing";                     # ContainerName=
      volumes = [ "/host/path:/container/path" ];
      environments.TZ = "Europe/Copenhagen";
      environmentFiles = [ config.age.secrets.foo.path ];
      publishPorts = [ "8080:8080" ];
      networks = [ "host" ];              # `host` == old network_mode = "host"
      devices = [ "/dev/dri/renderD128:/dev/dri/renderD128" ];
      healthCmd = "curl -fsS http://127.0.0.1:8080/health || exit 1";
    };
    # Extra systemd ordering is passed separately; network-online.target is added
    # by mkContainer already.
    after = [ "mosquitto.service" ];
  };
}
```

`containerConfig` vs container level is the one thing that bites: everything
that becomes a `[Container]` key goes in `containerConfig`; `serviceConfig`,
`unitConfig` and `autoStart` stay outside it.

`podmanArgs` is kept for flags quadlet-nix has no typed option for; no
home-infra container uses `--privileged`.

## Shared container defaults

`common/services/quadlet-defaults.nix` is a plain helper (not a NixOS module,
because an `attrsOf submodule` has no wildcard hook) that every container
declaration goes through:

- `After`/`Wants = network-online.target` (the arion behaviour quadlet does not
  add by itself), plus per-service `after` entries such as `mosquitto.service`
- `Restart=always` and `TimeoutStartSec=900` — same values as quadlet-nix's
  defaults, but kept in one fleet-owned place
- `LogDriver=journald` so container logs stay in the journal instead of
  container-local JSON files under the preserved `/var/lib/containers`
- `NoNewPrivileges=true` as baseline container hardening
- healthcheck defaults for any container that sets `healthCmd`:
  `HealthInterval=30s`, `HealthTimeout=5s`, `HealthRetries=3`,
  `HealthStartPeriod=2m`, `HealthOnFailure=kill` (an unhealthy container is
  killed and systemd's `Restart=always` brings it back). Services with slower
  startup override `healthStartPeriod`, `healthInterval`, etc.

## Image pinning policy

Every image is pinned to an explicit version tag **and** a manifest-list digest:

```nix
image = "ghcr.io/home-assistant/home-assistant:2026.12.3@sha256:...";
```

No container uses a floating tag (`:stable`, `:latest`) or
`autoUpdate = "registry"`. Bumping an image is a deliberate Nix change so it
goes through CI and review, and a moved or compromised upstream tag cannot
start running as root on the next boot. To bump:

```bash
skopeo inspect docker://ghcr.io/home-assistant/home-assistant:2026.12.3 | jq -r .Digest
# update image = "repo:newtag@sha256:<digest>" and run nix flake check
```

The fleet assertion suite fails if any container image lacks a registry host,
lacks a tag+digest, opts into auto-update, or was declared without `mkContainer`.

## Healthchecks

Containers that expose an HTTP endpoint have an explicit `healthCmd`, using a
tool that exists in the image:

| Container | Check |
|---|---|
| `authelia` | `wget --spider http://127.0.0.1:9091/api/health` (image script is a no-op without `X_AUTHELIA_HEALTHCHECK`) |
| `frigate` | `curl http://127.0.0.1:5000/api/version` |
| `homeassistant` | `curl http://127.0.0.1:8123/` (the image has no built-in HEALTHCHECK) |
| `matterjs-server` | `/usr/local/bin/healthcheck.sh` (`/health`) |
| `omada` | `/healthcheck.sh` (`https://127.0.0.1:8043/api/info`) |

`ialarm2mqtt` exposes no HTTP health endpoint and has no healthcheck.

## The containers

| Unit | File | Network | Notes |
|------|------|---------|-------|
| `frigate` | `common/services/frigate.nix` | `internal_net` | pinned `0.18.4`; not privileged: `CAP_PERFMON` only, `/dev/dri/renderD128` passthrough, container-private 1 GB shm, ports published on loopback, config bind-mounted from the store, no host D-Bus or host network |
| `homeassistant` | `common/services/homeassistant.nix` | `host` | pinned `2026.12.3`; not privileged, no host D-Bus, only `CAP_NET_ADMIN` + `CAP_NET_RAW` |
| `authelia` | `common/services/authelia.nix` | bridged | pinned `4.39.28`; publishes 9091 on loopback; secrets as `environmentFiles` |
| `omada` | `common/services/omada.nix` | `host` | pinned `6.2.14.11`; `stopTimeout = 60` |
| `matterjs-server` | `common/services/matterjs-server.nix` | `host` | pinned `1.6.2`; mounts `/var/lib/matterjs` (preserved) as `/data` |
| `ialarm2mqtt` | `common/services/ialarm2mqtt.nix` | bridged | pinned `v0.12.0`; config secret bind-mounted ro |

`mosquitto` and `zigbee2mqtt` are **native NixOS services**, not containers, and
are unaffected by quadlet.

## Shared networks

`internal_net` is declared once in `common/services/quadlet-networks.nix`.
Declaring the same network in two modules is an evaluation error, so it does not
belong in any single service file.

## Data directories

No data moved. Volumes point at `/var/lib/<service>`, and the directories are
created by `systemd.tmpfiles.rules` in the owning module (omada previously used
an activation script for this; it is now tmpfiles).

Because `/` is a stateless tmpfs on this host, every such directory must be
listed in `preservation.preserveAt."/persist"`, which binds
`/persist/var/lib/<service>` over it. Adding a container with a new persistent
path means adding it there too, or its data disappears on reboot.

## Exposure

Firewall and Caddy vhosts are declared in the host's `my.services.<name>`
(`modules/nixos/services.nix`), not in the container definitions. A container
that publishes a port and has no `my.services` entry is reachable only from the
host itself.

## Inspecting what was generated

```bash
# The exact systemd unit text quadlet will install
nix eval --raw ".#nixosConfigurations.server-home-1.config.virtualisation.quadlet.containers.frigate._configText"

# On the running host
sudo systemctl list-units --type=service | grep -i frigate
journalctl -u frigate -f
```

Quadlet units are generated into `/run/systemd/generator` at boot. The
generator does not read them from `/etc/containers/systemd` here: on a tmpfs
root `/etc` is still empty when generators run, so
`common/services/quadlet-boot-order.nix` renders the unit files into a store
path and points the generator at it through `QUADLET_UNIT_DIRS`.
