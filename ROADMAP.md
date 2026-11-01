# Roadmap: Munkiens Fleet

## Purpose

For the maintainer, and for implementation agents picking this up cold.

Horizon is **Now / Next / Later** — no dates, because there is one maintainer and
no stated cadence, so any date would be invented precision.

Scope is the whole repo: the flake's architecture, the host fleet, and the
gates that let a change reach a running machine. The decision this roadmap
should help make: **what to do next, and in what order, so that adding hosts
stays cheap and a broken commit cannot reach the fleet.**

The through-line: the repo is explicitly meant to become a fleet that grows
(see `docs/design/0001`), and two things currently make that expensive —
understanding a host requires knowing every module it inherits, and there is no
structural home for a host with different requirements. Most of the roadmap
below serves those two, plus the gates that make the change safe.

## Source material

- `docs/design/0001-fleet-architecture.md` — the 8-step refactor design; primary
  source for Now items 2–5.
- `docs/adr/0002-service-catalogue.md` — service catalogue decision and its
  alternatives.
- `docs/adr/0001-service-import-list.md` — partially superseded; its reasoning
  still governs whether the import list exists.
- `TODO.md` — three open items (matterjs exposure, `my.services`/`openFirewall`
  split, secrets ergonomics).
- `flake-parts/tests.nix` — `:20` derives checks from `nixosConfigurations`
  with **no host allowlist**; `:292` hardcodes `pc-anders`'s Home Manager config.
- `.github/workflows/checks.yml` — `hosts-build` matrix is `[pc-anders,
  server-home-1]`, hand-maintained separately from `flake-parts/hosts.nix`.
- `flake-parts/hosts.nix` — filesystem discovery + `platforms` table with an
  equality assertion.
- `common/services/gatus.nix:12,24` — hardcoded `localhost:5000` / `:1883`.
- `modules/nixos/profile.nix` — the `my.*` vocabulary and its consolidation
  rationale.
- Commit `54fb204` — the option-lifecycle breakage just repaired; the evidence
  that `nixpkgs` drift is an active hazard, not a hypothetical.
- Project memory: stated goals (growing fleet, fragile deploys, automatic
  rollback over staging gate, kiosk next).

## Constraints and assumptions

- **One maintainer.** Everything must be finishable in one sitting, and every
  step must be independently revertable.
- **No staging gate, by choice.** `comin` follows `main` on every host, so a bad
  commit reaches production automatically. CI is the only gate. This raises the
  value of ordering *gates before changes*.
- **Two hosts today**, both x86_64 with tmpfs root. Fleet growth is intended,
  not speculative.
- **Stateless root already done** — not a roadmap item, not to be re-proposed.
- **VM tests remain blocked** by hardcoded disk UUIDs in `hosts/*/filesystem.nix`.
- **`nixpkgs` is unpinned-branch (`nixos-unstable`)** and drifts via a CI update
  action. Option-lifecycle breakage recurs; assume it will happen again.

## Strategy

1. **Repair the gates first.** CI is the only thing between a typo and every
   host self-deploying it, and right now part of it is structurally unaware of
   hosts and part of it is red. Fixing the gates costs little and makes every
   later step safer.
2. **Make host addition structural, not asserted.** The refactor's payoff is
   that a host's minimality is a property of what it imports. That requires the
   service catalogue, not just a directory split.
3. **Kiosk as proof, not as a prerequisite.** The kiosk is the test case that
   the structure works, but it is *blocked* by the host-agnostic assumptions in
   `tests.nix`. Unblock that before building the kiosk.
4. **Defer anything that trades risk for tidiness.** Secrets migration and
   Matter exposure are real but isolated; doing them mid-refactor would conflate
   unrelated risky changes.

## Now

| Item | Type | Outcome | Why now / evidence | First slice | Depends on | Risk | Confidence | Next handoff |
|------|------|---------|--------------------|-------------|------------|------|------------|--------------|
| **Make host checks host-aware** | technical track | Adding a host with different requirements (no interactive user, no desktop) is possible without failing the fleet invariant suite for legitimate reasons | `tests.nix:20` applies **all** invariants to **every** host; `tests.nix:292` hardcodes `pc-anders`'s `munkien` HM config. The kiosk is described as "unblocked" but is not — this is the blocker | Add a per-host invariant selection (or explicit opt-out) and replace the hardcoded `hmUser` lookup with a derived one |
| **Gate hygiene** | technical track | CI is fully green and structurally aware of hosts, so a red result means a real problem | `check-flake-file` fails `--all-systems` on `armv6l-linux` (`cannot bootstrap GHC`); `hosts-build` matrix is hand-maintained separately from `hosts.nix`, so a new host can pass CI without ever being built | Exclude `armv6l-linux` from that check; derive the CI matrix from the same source as `flake-parts/hosts.nix` | — | LOW: both are small and local | HIGH | `writing-plans` |
| **Service catalogue, behaviour-neutral half** | technical track | Every service module is enabled by an option rather than by being imported, with hosts declaring their services explicitly | `common/services/gatus.nix` has an unconditional `enable = true`; host files therefore use two mechanisms for one concept (import = run, `my.services` = reach). ADR-0002 step 3–4 | Add `enable` (default false) under `mkIf` to every service module, set it explicitly per host, **prove evaluated config is unchanged** | Gate hygiene (so a regression is caught) | MED: a forgotten `enable` silently removes a running service. Mitigated by the identical-config requirement | HIGH | `writing-plans` |
| **Fix documentation drift** | capability | The repo describes itself accurately, so the next reader is not sent at files that no longer exist | README "Adding a host" step 6 still says add a `system`/`tags` entry — `tags` was removed and the table is `platforms`. README topology also says `flake-parts/hosts.nix` holds a "host registry (system/tags)" | Correct the README host checklist and topology block | — | LOW | HIGH: verified directly | Direct execution (small enough to just do) |
| **Resolve the kiosk's open design questions** | decision | The kiosk's shape is decided before any code is written: session, lockdown, what resets on reboot, separate host vs. mode | Project memory: kiosk is the next machine, described as "shared browser terminal", locked down, stateless. None of the mechanics are settled | A brainstorm pass producing a spec that `writing-plans` can consume | — | MED: unresolved requirements; may reveal the catalogue is under-specified | MED | `brainstorm` |

## Next

| Item | Type | Outcome | Why next / evidence | Prerequisite | Confidence | Likely handoff |
|------|------|---------|---------------------|--------------|------------|----------------|
| **Service catalogue, isolation half** | technical track | Services no longer depend on each other by hardcoded literal; a service on a host without its neighbour simply has no such dependency | `gatus.nix:12,24` hardcodes Frigate's and Mosquitto's addresses, so on a host without Frigate it monitors a dead URL. ADR-0002 step 5 | Behaviour-neutral half landed | MED | `writing-plans` |
| **Fleet-wide / opt-in module split** | technical track | A host's imports answer "what is this machine?" without tracing flags through every module | `modules/nixos/` contains `desktop.nix`, `gaming.nix`, `wifi.nix` and is imported wholesale into every host. `my.desktop.enable` is read 27 times | Catalogue landed; `my.desktop.enable`-as-graphical-session question answered | MED | `design-discussion` then `writing-plans` |
| **Build the kiosk host** | milestone | A third host exists with no interactive user, no desktop, no services — and it required a short, readable import list | Roadmap goal; project memory. This is the proof the structure works | Host-aware checks (Now) + module split (Next) | MED | `writing-plans` |
| **`my.domain` option** | feature | One option replaces the hardcoded `munkie.dk` in six places, so a second domain or off-site host does not require a grep | 3 in `common/services/authelia.nix`, 2 in `hosts/server-home-1/default.nix`, 1 in `modules/nixos/services.nix` | — | HIGH: mechanical | Direct execution |
| **Unblock VM tests** | technical track | Hosts can be boot-tested, so a change to boot/initrd/preservation is verified by booting rather than by assertion | Blocked by hardcoded disk UUIDs in `hosts/*/filesystem.nix`; `disko.nix` is an empty stub. Becomes cheap once a second, test-only layout exists | Kiosk (provides a cheap layout to model) | MED | `brainstorm` |

## Later

- **Off-site host** — plausible per project memory. Signal to pull forward: the
  kiosk proving that host addition is cheap, or a concrete need for off-site
  capacity.
- **Secrets ergonomics** — `just deploy` rekeys everything; Vault/SOPS/leaner
  agenix were considered and remain unstarted (`TODO.md`). Signal: rekeying
  becomes frequent enough to hurt, or a second maintainer appears.
- **`my.services` vs `openFirewall` reconciliation** — `caddy` and `glances` own
  their ports outside `my.services`. Signal: the split actually causes a
  mistake. Currently documented and harmless (`TODO.md`).
- **Matter commissioning reachability** — needs a decision about the home
  network, not code. Signal: Matter commissioning is attempted and fails.
- **Raspberry Pi host (`aarch64-linux`)** — the maintainer expects to want one
  eventually. The platform is viable: `aarch64-linux` is one of the three kept
  in `systems` and `check-flake-file` builds there. What is missing is that
  **nothing in CI builds it** and no such host exists. Signal: hardware
  acquired. See the dependency map for the `armv7l` limit.

## Dependency map

- **Host-aware checks → Kiosk.** Without it, a third host inherits desktop-and-
  server invariants and fails for legitimate reasons.
- **Gate hygiene → Service catalogue.** The catalogue touches every host; doing
  it while part of CI is red or host-blind means a regression has nowhere to
  surface.
- **Catalogue (neutral) → Catalogue (isolation) → Module split.** Isolation
  requires every service to be option-enabled first; the split is where the
  "what is this machine" payoff lands.
- **Kiosk → VM tests.** The kiosk supplies the second, simpler disk layout that
  makes a test-only layout worth writing.
- **Kiosk design decision → Kiosk build.** Build before deciding what the kiosk
  *is* and the work gets redone.

## Platform constraints

Recorded so they are not re-derived, and so a future host does not discover them
the hard way. See PRINCIPLES §14.

- **`aarch64-linux` is viable but unexercised, by decision (2026-11-01).** It is
  one of the three systems kept in `systems`. No CI job builds it: the
  `flake-check` job runs bare `nix flake check`, which covers only the runner's
  own `x86_64-linux`.

  Exercising it honestly is more expensive than it looks. `nix flake check`
  *builds and runs* checks, it does not merely evaluate them, and
  `check-flake-file`'s `buildCommand` invokes `prune-lock-check` — an
  `aarch64-linux` binary. Verifying it on an x86_64 runner therefore needs
  qemu/binfmt (slow, inconsistent under the Nix sandbox) or a native ARM
  runner (paid tier). Evaluation-only checking would prove the checks
  *evaluate*, which is the realistic rot, but not that they run.

  Decision: defer until a Raspberry Pi host exists, then justify a native
  builder with a real target. CI stays fast meanwhile. This is a deliberate
  exception to PRINCIPLES §14, which records it as an accepted gap.
- **`aarch64-darwin` is in the same state** — declared, never built, deferred
  for the same reason.
- **`armv7l` is not available, and cannot be restored by editing a list.** A
  32-bit Pi (Pi 2, Pi Zero, Pi 3 in 32-bit mode) is `armv7l-linux`. It was pruned
  because `nix-auto-follow` publishes no package for it, so flake-file's
  prune-lock module cannot evaluate. Supporting 32-bit ARM means changing the
  flake-file setup, not the `systems` list.
- **`riscv64-linux` and `i686-linux` have GHC but no `nix-auto-follow`**, and are
  pruned for the same reason. `powerpc64le-linux`, `armv6l-linux` and
  `x86_64-freebsd` fail on GHC as well.
- **`systems` does not decide a host's platform.** That comes from the
  `platforms` table in `flake-parts/hosts.nix`.

## Decisions and tradeoffs

- **Decision:** Gates before refactor, refactor before kiosk, kiosk before
  polish.
  - **Why:** `comin` deploys `main` automatically with no staging gate, so CI is
    the only protection. A refactor touching both hosts while the gate is
    host-blind is the worst possible ordering.
  - **Tradeoff:** delays the visible payoff (a third host) by two items.

- **Decision:** The kiosk is a *milestone*, not a phase.
  - **Why:** it is a verifiable outcome that proves the architecture, and it
    gates VM tests. Treating it as a phase would hide that it is the test.
  - **Tradeoff:** none material.

- **Decision:** `Now` contains no secrets work despite it being in `TODO.md`.
  - **Why:** it is explicitly "not urgent — the current setup works", and it
    would trade a working system's risk profile for tidiness mid-refactor.
  - **Tradeoff:** `just deploy`'s full rekey stays rough.

## Not now

- **Secrets manager migration** — working today, explicitly not urgent; would
  conflate two risky changes.
- **Matter commissioning ports** — needs a network decision, not code.
- **Dissolving the service import list entirely** (registry-only) — ADR-0002
  keeps the list so a registry typo is an eval error, not a silently absent
  service. Revisit only after the kiosk proves the registry.
- **`import-tree` over `common/services` with per-module guards** — rejected in
  both ADR-0001 and ADR-0002: every service's code present on every host.
- **Committing to a release cadence** — no capacity evidence; dates would be
  invented.

## Open questions

### Resolve before committing Now work

- **Does `my.desktop.enable` survive as "this is a graphical session" while
  desktop *modules* become imported by name?** It is read 27 times, including
  from `modules/home/`. Splitting one flag into a flag plus an import may or may
  not be clearer → `design-discussion` before the module-split item.
- **Should `modules/home/` be imported twice?** It arrives via both
  `modules/nixos/home-manager.nix` (`sharedModules`) and
  `users/munkien/home.nix` (`import-tree ../../modules/home`). Confirm before
  removing; if both reach the same config, one is dead weight → `questions`.

### Watch signals

- **`nixpkgs` drift breaking evaluation again** (as in `54fb204`). If the CI
  update action opens a PR that fails `hosts-build`, treat option-lifecycle
  breakage as a recurring cost and consider pinning `nixpkgs` to a release
  branch.
- **`agenix-rekey` evaluating as `unknown`** in `nix flake show` — an output
  that is already broken independently of any roadmap item.
- **A `sha256` mismatch between `skills-lock.json` and on-disk skills.** Every
  refreshed skill reports DIFFERS, which suggests the lock hashes something
  other than a plain `SKILL.md` digest. Unresolved; not urgent.

## Review cadence

Revisit after the kiosk exists: that is the point at which the architecture's
central claim (host addition is cheap) is either proven or falsified, and it is
also when VM tests become worth starting.

## Immediate next actions

- [x] Fix the README "Adding a host" checklist and topology block (`81b9ee3`).
- [x] Gate hygiene: passable `--all-systems`, host-aware CI matrix (`8de5142`).
- [ ] Write the host-aware-checks plan (`writing-plans`) — this unblocks the kiosk.
- [ ] Decide the `my.desktop.enable` question (`design-discussion`) before the
      module split, not during it.
- [ ] Run a `brainstorm` on the kiosk's design so item 5 of `Now` becomes a spec.
