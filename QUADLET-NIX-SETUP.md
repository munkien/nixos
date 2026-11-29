# Quadlet containers on home-server-1

How the home-infra containers are declared. This replaces `QUADLET-NIX-SETUP.md`
and `QUADLET-NIX-DATA-SETUP.md`, which described a module layout
(`modules/nixos/quadlet-nix.nix`, `virtualisation.quadlet.users.<name>`) and an
upstream fork (`mirkolenz/quadlet-nix`) that this repo never used. They also
proposed relocating service data to `/data/...`, which is not what happened:
the container volumes still point at the original paths, so no data moves.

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

- `virtualisation.podman.dockerSocket.enable`
- adding `my.containers.user` to the `podman` / `docker` groups
- preserving `/var/lib/containers` (images/layers are state, not config)

Podman auto-update *is* provided, via `virtualisation.quadlet.autoUpdate`.

## Where a container is declared

Each service owns its own container, in `common/services/<service>.nix`. The
declaration surface is:

```nix
virtualisation.quadlet.containers.<unit-name> = {
  # podman flags (image, volumes, ports, env, ...) nest under containerConfig
  containerConfig = {
    image = "ghcr.io/example/thing:stable";
    name = "thing";                       # ContainerName=
    volumes = [ "/host/path:/container/path" ];
    environments.TZ = "Europe/Copenhagen";
    environmentFiles = [ config.age.secrets.foo.path ];
    publishPorts = [ "8080:8080" ];
    networks = [ "host" ];                # `host` == old network_mode = "host"
    devices = [ "/dev/dri/renderD128:/dev/dri/renderD128" ];
  };
  # systemd flags stay at the container level
  serviceConfig.Restart = "always";
};
```

`containerConfig` vs container level is the one thing that bites: everything
that becomes a `[Container]` key goes in `containerConfig`; `serviceConfig`,
`unitConfig` and `autoStart` stay outside it.

`podmanArgs` has no typed equivalent for a few flags — `--privileged` in
particular is passed as `podmanArgs = [ "--privileged" ]`.

## The containers

| Unit | File | Network | Notes |
|------|------|---------|-------|
| `frigate` | `common/services/frigate.nix` | `internal_net` | `--privileged`, `/dev/dri` passthrough, config bind-mounted from the store |
| `homeassistant` | `common/services/homeassistant.nix` | `host` | `--privileged`, dbus socket |
| `authelia` | `common/services/authelia.nix` | bridged | publishes 9091; secrets as `environmentFiles` |
| `omada` | `common/services/omada.nix` | `host` | `stopTimeout = 60` |
| `matterjs-server` | `common/services/matterjs-server.nix` | `host` | `Restart = "unless-stopped"` |
| `ialarm2mqtt` | `common/services/ialarm2mqtt.nix` | bridged | config secret bind-mounted ro |

`mosquitto` and `zigbee2mqtt` are **native NixOS services**, not containers, and
are unaffected by quadlet.

## Shared networks

`internal_net` is declared once in `common/services/quadlet-networks.nix`.
Declaring the same network in two modules is an evaluation error, so it does not
belong in any single service file.

## Data directories

No paths moved. Each volume still points at its original location, and the
directories are created by `systemd.tmpfiles.rules` in the owning module
(omada previously used an activation script for this; it is now tmpfiles).

Because `/` is a stateless tmpfs on this host, anything under `/persist` must be
listed in `preservation.preserveAt`. Adding a container with a new persistent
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

Quadlet units are generated into `/run/systemd/generator` at boot; the source of
truth is `/etc/containers/systemd/*.quadlet`, written by this flake.
