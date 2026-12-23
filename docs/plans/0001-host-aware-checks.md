# Plan: host-aware fleet checks

**Status:** Implemented. Kept as a record of what was planned and what changed
during implementation. The Context section describes `flake-parts/tests.nix` as
it was *before* this work; line numbers in it no longer match. Two things have
moved on since the plan was executed and are noted inline: the user-option
checks (§4) and the CI jobs (step 7, Verification).

## Context

`flake-parts/tests.nix` evaluates the full invariant suite against **every**
host in `nixosConfigurations`. Two things assume the current two hosts:

1. `:20` — `hosts = inputs.self.nixosConfigurations;` with no allowlist. Every
   host added to the repo is automatically subjected to all six invariant
   groups.
2. `:292` — `hmUser = inputs.self.nixosConfigurations.pc-anders.config.home-manager.users.munkien;`
   hardcodes one host's Home Manager user.

This is the concrete blocker on the kiosk. A kiosk has no desktop, no
interactive user, and no `munkien` Home Manager config, so:

- `desktopInvariants` assert relationships about `my.desktop.enable` and SDDM
  that are meaningless on a kiosk
- `hmUser` would fail outright if `pc-anders` were ever renamed or removed, and
  is simply the wrong lookup for a fleet with more than one user-bearing host

Only some invariants are genuinely fleet-wide. `tmpfs-root`, `persist-*`,
`ssh-no-password-auth`, `stateless-root-requires-immutable-users` and
`tailscale-enabled` *should* apply to a kiosk. `graphical-implies-sddm` should
not. The suite currently cannot tell the difference.

## Goal

Adding a host with different requirements works without editing `tests.nix`, and
the invariants that *do* apply to it still run. A kiosk inherits the fleet-wide
truths and is exempt from the desktop ones, by declaration rather than by
special-casing.

## Non-goals

- Changing what any existing host is checked against. `pc-anders` and
  `server-home-1` must produce **identical** check results throughout.
- Making assertions optional. Every invariant still runs somewhere.
- VM tests. Still blocked by hardcoded disk UUIDs.

## Design

> **Amended during implementation.** The classification below was written before
> the code existed and two rows of it were wrong. `serverInvariants` turned out
> to be fleet-wide, and one assertion inside `desktopInvariants`
> (`headless-has-no-display-manager`) had to move out to a fleet-wide group. The
> table records what was *built*, not what was first planned; the reasoning for
> each correction is in the "Corrections" subsection.

### 1. Classify every invariant

Each group is assigned a scope. The rule: an invariant belongs to the narrowest
scope that is still true of every host in it — but **only for assertions that
are meaningless off-scope**. An assertion that is already conditional internally
belongs to every host, because scoping it away removes a guard.

| Group | Scope | Why |
|---|---|---|
| `fleetInvariants` | **all hosts** | tmpfs root, `/persist`, SSH hardening, comin, tailscale, immutable users — true of any host in this fleet, kiosk included |
| `portabilityInvariants` | **all hosts** | They assert the *baseline* works without a user; a kiosk is the proof case |
| `removedOptionsInvariants` | **all hosts** | Guards against dead config returning; cheap and universal |
| `rollbackInvariants` | **all hosts** | Manual rollback invariants (boot counting off, systemd-boot menu retains generations) are fleet-wide by design |
| `serverInvariants` | **all hosts** | Both assertions are already conditional inside (`my.desktop.enable ->`, `zigbee2mqtt.enable ->`). Scoping to "server" would stop `no-home-infra-on-desktop` guarding desktops — the one thing it exists for |
| `graphicalExclusionInvariants` | **all hosts** | New group. `headless-has-no-display-manager` asserts the *absence* of a display stack on non-desktop hosts, so it must run on servers and kiosks, not only desktops |
| `desktopInvariants` | **desktop only** | `graphical-implies-sddm`, `graphical-implies-plasma`, `gaming-implies-desktop` — all assert the *presence* of desktop-only things |

### 1a. Corrections made during implementation

**`serverInvariants` is fleet-wide, not server-scoped.** The plan scoped it to
`"server"` on the reading that its name meant "assertions about servers". The
first behaviour-neutral comparison showed that silently dropped
`no-home-infra-on-desktop-*` from `pc-anders` — an assertion whose entire
purpose is to fire *on a desktop*. Both of its assertions were already guarded
by `->`; the group needed no scoping at all.

**`headless-has-no-display-manager` had to leave `desktopInvariants`.** It
asserts `my.desktop.enable || !sddm.enable`. Scoping it to role `desktop` would
disable it on precisely the hosts it protects. It moved to its own fleet-wide
group rather than staying in a desktop-only one.

Both were caught by the same instrument: comparing the full sorted list of
assertion *names* per host before and after the change. A "checks still pass"
signal would have missed both, because the suite would simply have been checking
less.

A handful of assertions inside `fleetInvariants` are conditional already
(`graphical-implies-sddm` style) — those stay where they are and rely on `->`,
not on scope. Only assertions that are *meaningless* on a non-matching host move
scope.

### 2. Declare the role per host

Add `my.role` to `modules/nixos/profile.nix`:

```nix
role = lib.mkOption {
  type = lib.types.enum ["server" "desktop" "kiosk"];
  default = "server";
  description = ''
    What this machine is for. Selects which invariant group applies in
    flake-parts/tests.nix. Not a feature flag: it does not enable anything,
    it only decides which assertions are meaningful.
  '';
};
```

Set explicitly in each host file: `pc-anders = "desktop"`,
`server-home-1 = "server"`. The kiosk later sets `"kiosk"`.

**Why an option rather than inferring from `my.desktop.enable`:** inference is
the circular-assertion trap from PRINCIPLES §7. A host whose desktop module
failed to import would silently get a weaker invariant set, and the suite would
pass because the thing it was checking disappeared. Declared role fails loudly.

**Why `default = "server"`:** the conservative default. A new host gets the
fleet-wide set plus the server set; the strictest applicable combination without
a desktop. Desktop invariants are the ones that need opting into, because they
assert the *presence* of things.

### 3. Select groups by role

As built:

```nix
invariantsFor = hostName: cfg:
  fleetInvariants hostName cfg
  ++ portabilityInvariants hostName cfg
  ++ rollbackInvariants hostName cfg
  ++ removedOptionsInvariants hostName cfg
  ++ serverInvariants hostName cfg
  ++ graphicalExclusionInvariants hostName cfg
  ++ lib.optionals (cfg.my.role == "desktop") (desktopInvariants hostName cfg);
```

Only `desktopInvariants` is role-scoped. The plan's version also scoped
`serverInvariants` to `"server"`; see §1a for why that was wrong.

`allAssertions` is replaced by `invariantsFor`. `perHostChecks` keeps its shape,
so per-host check names (`fleet-assertions-<host>`) are unchanged.

### 4. De-hardcode `hmUser`

Replace the single hardcoded lookup with a derived one:

```nix
# The user-option checks need *a* Home Manager config to inspect. Derive it
# rather than naming a host, so renaming or removing pc-anders does not break
# the suite. Null when no host has one (e.g. a fleet of headless hosts).
hmUser =
  let
    candidates = lib.filterAttrs (_: h: h.config.home-manager.users != {}) hosts;
  in
    if candidates == {}
    then null
    else (builtins.head (lib.attrValues candidates)).config.home-manager.users;
```

Nullability: `user-options` checks are wrapped in `lib.optionals (hmUser != null)`.
Asserting on `null` attributes would defeat the purpose of the fix.

As built, the derivation also has to pick the *user* within the host rather than
assuming the key is `munkien`, so it filters to users that have a `my.user`
attribute. Without that, the derived lookup reintroduces a username assumption
in a different form.

> **Superseded.** That filter made the check vacuous: if the module declaring
> `my.user` stopped being imported, the filter matched nobody and the check
> passed on the regression it exists to catch. `tests.nix` no longer has a
> single `hmUser`. `fleet-assertions-user-options` now runs over **every** Home
> Manager user on every host (`hmUsers`), asserts that each one carries
> `my.user`, and asserts that a host with `my.role = "desktop"` has at least one
> Home Manager user.

### 5. Guard the classification itself

The failure mode this can introduce: an invariant silently orphaned — defined
but never selected, so it never runs. Add a repo-level check:

```nix
"fleet-assertions-invariant-coverage" = ...
```

**The first implementation of this check was circular and passed while the bug
was present.** It summed the assertions each group function returns and asserted
the total was non-zero — but a group wired into nothing still returns its
assertions if you call it directly, so `desktopInvariants` looked healthy even
with its selection line deleted. The working version instead computes the set of
assertion *names actually selected* by `invariantsFor`, and checks that each
group contributes at least one name to it.

It was negative-tested by deleting the desktop selection: the check must fail
with `Invariant group(s) produce assertions that invariantsFor never selects for
any host: desktop`. A coverage check that has never been seen to fail is not
evidence of anything.

This is the negative test PRINCIPLES §7 asks for: a group that is wired to
nothing fails here rather than passing silently.

## Steps

As executed:

1. Add `my.role` to `modules/nixos/profile.nix`; set it in both host files.
2. Capture the baseline: every assertion name per host, via a temporary
   `flake.assertionsQa` output (removed before commit).
3. Add `invariantsFor`, replacing `allAssertions`. **This is where two
   classifications turned out wrong** — see §1a. The name comparison caught
   both.
4. Derive `hmUser`; guard the `user-options` checks on non-null.
5. Add the invariant-coverage check, negative-test it, and fix its first
   circular version.
6. Simulate a kiosk host locally; confirm it evaluates, that its assertion names
   exclude the three desktop-only assertions and include the fleet-wide ones,
   and that the check passes. Remove it.
7. Derive CI's `fleet-assertions` matrix — a step the plan did not originally
   contain. The matrix was a hand-written list of four names, the same
   host-blind pattern already fixed for `build-hosts` in `8de5142`. Without
   this, a new host's check would run under `nix flake check` but not in the
   `fleet-assertions` job.
8. Update `README.md` and `ROADMAP.md`.

The plan's original step 6 (docs) was moved last, and its original claim that
step 2 was "no behaviour change" was only true of `pc-anders`. `server-home-1`
loses three desktop-only assertions by design, so "identical" was the wrong
standard; "identical except the intentionally rescoped ones" is correct.

## Verification

- **Step 3 gate:** `nix build .#checks.x86_64-linux.fleet-assertions-pc-anders`
  and `…-server-home-1` both succeed, and the assertion *names* they would
  produce are identical before and after. Compare by rendering the assertion
  name lists with `nix eval`, not by trusting that the build passed.
- **Step 7:** a throwaway host with `my.role = "kiosk"`, no `users/munkien`
  import, no desktop. Its check must evaluate and its assertion names must
  include `tmpfs-root-*` and exclude `graphical-implies-sddm-*`.
- `nix flake check` clean, `pre-commit-check` clean.
- CI: when this plan was written, the `fleet-assertions` matrix in
  `.github/workflows/checks.yml` listed check names by hand, so a new host's
  check would have run under `nix flake check` but not in that job. Step 7
  derived the matrix from the flake. The separate matrix jobs have since been
  removed altogether: the `flake-check` job runs `nix flake check`, which
  covers every `fleet-assertions-*` check and the evaluation of every host, and
  `build-servers` builds every host with `my.role == "server"` from a list
  derived from the flake. Nothing in the workflow names a host or a check by
  hand.

## Risks

- **An invariant could be dropped by mis-classification**, making the suite
  weaker while still green. Mitigated by step 5's coverage check and step 3's
  name comparison.
- **`my.role` is a second source of truth** alongside `my.desktop.enable`. They
  can disagree — a host could be `role = "desktop"` with `desktop.enable =
  false`. Add an assertion: `role == "desktop" -> my.desktop.enable`. The
  converse is *not* asserted, because a kiosk may run a graphical session
  without being a desktop.
- **Scope creep**: this plan does not touch the service catalogue or the module
  split, even though `my.role` and the kiosk overlap with both.

## Open question

Does `my.role` belong in `profile.nix` (fleet vocabulary, where this plan puts
it) or should the kiosk's role be expressible some other way? The roadmap's
open question — whether `my.desktop.enable` survives as "this is a graphical
session" — interacts here. Resolution if it becomes confusing: `my.role`
answers "which invariants apply", `my.desktop.enable` answers "is there a
graphical session", and they are allowed to differ in exactly one case: a kiosk.
