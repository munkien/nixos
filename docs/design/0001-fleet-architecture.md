# Design: fleet architecture for host #3 and beyond

**Status:** Proposal — the structural decisions (enable-as-option, registry,
module split, `my.domain`) are still awaiting approval and unimplemented. Parts
have landed independently and are marked inline: decision 4 for Gatus, most of
the incidental defects, and the host-aware checks that blocked step 8.
**Companion:** `docs/adr/0002-service-catalogue.md`

## The problem being solved

Not evaluation speed. Two things:

1. **Cognitive cost.** Understanding a host requires knowing what every module
   imported into it does with every flag. `modules/nixos/` is imported wholesale
   into every host, and contains `desktop.nix`, `gaming.nix` and `wifi.nix`
   alongside `boot.nix`. A reader cannot answer "what is this machine?" by
   reading its host file.
2. **Adding hosts with different requirements.** The kiosk is the forcing case:
   no interactive user, no desktop, no services. Its minimality is currently an
   assertion about flags rather than a property of what it imports.

Secondary: **service isolation.** Services are co-located but not independent.
`gatus.nix` hardcodes Frigate's and Mosquitto's addresses. Nothing declares that
dependency, so it is invisible and unenforced. *(Since fixed for Gatus — see
decision 4.)*

## What is already right and stays

- `my.services` as the single exposure surface, with the assertion that a
  `hostname` requires something to proxy to. This is the best idea in the repo.
- `import-tree` for module discovery instead of a hand-maintained central list.
- Hosts discovered from the filesystem, with `platforms` asserted against
  `hosts/` so a host cannot silently vanish.
- Evaluation-level assertions rather than VM tests, until disk layouts allow
  otherwise.
- `flake-file` generating `flake.nix`, with `check-flake-file` gating agreement.
- The systemd-boot menu rollback setup; untouched by this work.

## Decisions

### 1. Enablement becomes an option

`my.services.<name>` gains `enable` (default `false`). Today a service is
enabled by being imported and provides no flag — `common/services/gatus.nix` has
`enable = true` unconditionally. Host files therefore use two mechanisms for one
concept: the import list for "runs here", `my.services` for "reachable".

After: both live in one block.

```nix
my.services = {
  frigate.enable = true;
  frigate.hostname = "frigate.${config.my.domain}";
  frigate.ports = [5000 8554 1984];

  mosquitto.enable = true;
  mosquitto.ports = [1883];   # runs, LAN-only
};
```

`enable` and exposure stay **separate** deliberately. A LAN-only service needs
to say "run, do not expose" without inventing a `hostname`. Collapsing them was
considered and rejected — see ADR-0002 alternatives.

### 2. The import list stays, with disagreement made loud

ADR-0001's load-bearing objection was "two lists that must agree". This design
keeps the import list and makes disagreement **detected**:

- imported, no `enable` → assertion fails, naming the service
- `enable`, not imported → assertion fails, naming the service
- registry entry with a path that does not exist → eval error

So the list remains greppable and explicit, while the failure mode ADR-0001
feared becomes an error message instead of silence.

### 3. A registry maps name to path

`common/services/registry.nix`:

```nix
{
  gatus = ./gatus.nix;
  frigate = ./frigate.nix;
  mosquitto = ./mosquitto.nix;
  # ...
}
```

The registry exists so that a host can import a service by name without
repeating a relative path, and so that "is this service known?" has one answer.
It does not replace `import-tree` for discovery of `modules/`.

### 4. Cross-service references become config reads

`gatus` stops hardcoding endpoints. Instead:

```nix
settings.endpoints = lib.mapAttrsToList mkEndpoint cfg.my.services;
```

with the endpoint URL derived from `hostname` when set, falling back to
`127.0.0.1:<first port>` otherwise. A Gatus on a host without Frigate then
simply has no Frigate endpoint, rather than a dead one.

This is the change that actually delivers "isolating services".

*Implemented for Gatus:* `common/services/gatus.nix` derives one local TCP check
per `my.services` entry (`127.0.0.1:<proxyPort or first port>`) and, for every
entry with a `hostname`, a second check through Caddy with a
certificate-expiry condition. Other services still name their neighbours by
literal (e.g. `zigbee2mqtt.nix` → `mqtt://127.0.0.1:1883`).

### 5. Fleet-wide and opt-in split

`modules/nixos/` keeps only what every host genuinely needs: boot, nix, locale,
ssh, preservation, tailscale, system, avahi, smartd, comin, profile, services.

Moved out, imported by name:

| Module | Becomes |
|---|---|
| `desktop.nix` | opt-in, imported by desktops |
| `gaming.nix` | opt-in, imported by gaming hosts |
| `wifi.nix` | opt-in, imported by hosts with wifi |
| `home-manager.nix` + `modules/home/` | opt-in, imported by hosts with an interactive user |
| `ananicy.nix` | opt-in |
| `tools.nix` | fleet-wide (keep) |

`my.desktop.enable` stops gating an already-imported module. For a host where
desktop modules are not imported, the flag is meaningless and the host file is
shorter for not carrying it.

**Note:** `my.desktop.enable` is read 27 times in the tree. Some of those are
consumers in `modules/home/`, which still need a way to ask "is this a desktop
session?". That question may need its own option that does not imply importing
the desktop module — to be settled during implementation, not assumed here.

### 6. One domain option

`my.domain` replaces the six hardcoded `munkie.dk` occurrences: three in
`common/services/authelia.nix`, two in `hosts/server-home-1/default.nix`, and
one in the `my.services` example in `modules/nixos/services.nix`.

### 7. Vocabulary stays consolidated

`my.*` is currently declared across four files (`profile.nix`, `nix.nix`,
`services.nix`, `common/services/frigate/config.nix`), which is the problem
`profile.nix`'s own comment says consolidation was meant to solve. Keep option
declarations in `profile.nix` and `services.nix`; move `my.frigateSettings` and
`my.flakeDir` declarations into them. Service *policy* options live with the
services surface, not with the service that consumes them.

## Incidental defects found while reading

Fix opportunistically; none is structural:

- **Fixed.** `modules/home/` was imported **twice** — once via
  `modules/nixos/home-manager.nix` (`sharedModules`) and again via
  `users/munkien/home.nix` (`import-tree ../../modules/home`). The import in
  `users/munkien/home.nix` was removed.
- **Fixed.** `.gitignore` had a duplicate bare `result` entry inside the
  JetBrains block.
- **Fixed.** README "Adding a host" step 6 said to add "a registry entry in
  `flake-parts/hosts.nix` (`system`, `tags`)"; `tags` was removed and the table
  is now `platforms`.
- **Fixed.** `check-flake-file` failed `--all-systems` on `armv6l-linux`
  (`cannot bootstrap GHC on this platform`); the platforms that cannot run it
  are now excluded from `systems` in `flake-parts/default.nix`.
- `modules/nixos/disko.nix` was an empty stub (removed 2026-12-23, together with the `disko` input).

## Sequencing

Each step is independently verifiable and can stop the work.

1. **Incidental fixes.** README, `.gitignore`, armv6l exclusion. Small, removes
   red herrings from later debugging.
2. **Generate a service inventory.** List every service module, whether it has
   an `enable` flag, which hosts import it, and what it hardcodes. This is a
   read-only audit and produces the checklist for step 3.
3. **Add `enable` to every service module** under `mkIf`, defaulting false, and
   set it explicitly in each host. Behaviour must be **identical** afterwards —
   verified by comparing `nixosConfigurations.<host>.config` before and after.
4. **Add the registry and the disagreement assertions.** Still behaviour-neutral.
5. **Convert cross-service references to config reads**, starting with `gatus`.
   Verify by removing Frigate from a test host and confirming Gatus loses the
   endpoint instead of monitoring a dead URL.
6. **Split fleet-wide from opt-in**, move `desktop`/`gaming`/`wifi`/`home-manager`.
   Resolve the `my.desktop.enable`-as-a-question problem here.
7. **Introduce `my.domain`.**
8. **Add the kiosk.** The proof the structure works.

Steps 3–7 touch every host, so they are worth doing as one branch, but each is
separately revertable.

## How "better" is verified

The refactor is justified by cognitive cost, which resists measurement, so
define it by observable tests:

- **The kiosk test.** A host with no interactive user, no desktop, no services
  should require an import list you can read in ten lines. If it needs flags to
  undo things, the split failed.
- **The deletion test.** Removing a service from a host removes its
  configuration and its exposure with no leftover literal elsewhere.
  **Caveat (resolved — see `docs/plans/0001-host-aware-checks.md`; invariant
  groups are now selected by `my.role` and the Home Manager lookup is derived):**
  this could not be tested by simply adding a third host, because
  `flake-parts/tests.nix` derives its checks from `inputs.self.nixosConfigurations`
  (line 20) with no host allowlist. Every host added to the repo is
  automatically subjected to the full fleet invariant suite — including the
  tmpfs-root, `/persist` and password-auth assertions — and `tests.nix:292`
  hardcodes `pc-anders`'s `munkien` Home Manager config. A kiosk may therefore
  fail the suite for legitimate reasons and will need either an explicit opt-out
  or per-host invariant selection. **This is a concrete step-8 blocker, not a
  theoretical one.**
- **The reading test.** "What is this machine?" is answerable from
  `hosts/<name>/default.nix` alone.
- **Behavioural identity.** For steps 3–5, the fully evaluated config of both
  existing hosts is unchanged. `nix eval` the config before and after and
  diff it.

## Risks

- **`enable` defaults to false** means a forgotten `enable` silently removes a
  running service. Mitigated by the step-3 requirement that evaluated config is
  identical afterwards, and by the assertion that an import without `enable`
  fails.
- **The registry is a second place to forget.** Mitigated by the existence
  assertion. If it proves annoying, ADR-0002 records dropping it as a
  deliberate alternative.
- **Step 6 is the one that can destabilise the running fleet**, because it
  changes what a host imports rather than only what it configures. Keep it
  last among the behaviour-changing steps, and deploy server-home-1 before
  pc-anders.
- **This reopens an ADR.** That is deliberate and argued in ADR-0002. If the
  argument does not persuade, stop at step 5, which delivers service isolation
  without restarting the ADR-0001 debate.

## Open questions for the human

1. ~~Should `modules/home/` import be dropped from `users/munkien/home.nix` at the
   same time, or verified separately first?~~ Resolved: it was dropped;
   `modules/home` now reaches Home Manager only through `sharedModules` in
   `modules/nixos/home-manager.nix`.
2. For step 6, does `my.desktop.enable` remain as "this is a graphical session"
   (read by Home Manager) while desktop *modules* become imported by name? That
   splits one flag into a flag plus an import, which may or may not be clearer.
3. Is `common/services/` still the right home once a registry exists, or should
   service modules live under `modules/services/` so all module trees are
   siblings?
