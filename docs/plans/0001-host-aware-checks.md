# Plan: host-aware fleet checks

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

### 1. Classify every invariant

Each group is assigned a scope. The rule: an invariant belongs to the narrowest
scope that is still true of every host in it.

| Group | Scope | Why |
|---|---|---|
| `fleetInvariants` | **all hosts** | tmpfs root, `/persist`, SSH hardening, comin, tailscale, immutable users — true of any host in this fleet, kiosk included |
| `portabilityInvariants` | **all hosts** | They assert the *baseline* works without a user; a kiosk is the proof case |
| `removedOptionsInvariants` | **all hosts** | Guards against dead config returning; cheap and universal |
| `rollbackInvariants` | **all hosts** | Boot counting + health gate are fleet-wide by design |
| `desktopInvariants` | **graphical only** | `my.desktop.enable -> sddm`, display-manager relationships |
| `serverInvariants` | **server only** | Already keyed on `my.desktop.enable`, but semantically "this is the server" |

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

```nix
invariantsFor = hostName: cfg: let
  role = cfg.my.role;
in
  fleetInvariants hostName cfg
  ++ portabilityInvariants hostName cfg
  ++ rollbackInvariants hostName cfg
  ++ removedOptionsInvariants hostName cfg
  ++ lib.optionals (role == "desktop") (desktopInvariants hostName cfg)
  ++ lib.optionals (role == "server") (serverInvariants hostName cfg);
```

`allAssertions` is replaced by `invariantsFor`. `perHostChecks` keeps its shape,
so check names (`fleet-assertions-<host>`) are unchanged and the CI matrix keeps
working.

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

### 5. Guard the classification itself

The failure mode this can introduce: an invariant silently orphaned — defined
but never selected, so it never runs. Add a repo-level check:

```nix
"fleet-assertions-invariant-coverage" = ...
```

It evaluates each group against `pc-anders` (a desktop host) and asserts every
group contributed at least one assertion across the fleet. This is the negative
test PRINCIPLES §7 asks for: a group that is wired to nothing fails here rather
than passing silently.

## Steps

1. Add `my.role` to `modules/nixos/profile.nix`; set it in both host files.
2. Add `invariantsFor`, replacing `allAssertions`. No behaviour change: with
   `pc-anders` as `desktop` and `server-home-1` as `server`, the selected set is
   identical to today's concatenation.
3. **Verify step 2 is behaviour-neutral** — see below — before touching `hmUser`.
4. Derive `hmUser`; guard the `user-options` checks on non-null.
5. Add the invariant-coverage check.
6. Update `README.md` (feature table) and `ROADMAP.md`.
7. Simulate a kiosk host locally, confirm it evaluates and that its check set
   excludes desktop invariants *and* includes fleet ones. Do not commit it.

## Verification

- **Step 3 gate:** `nix build .#checks.x86_64-linux.fleet-assertions-pc-anders`
  and `…-server-home-1` both succeed, and the assertion *names* they would
  produce are identical before and after. Compare by rendering the assertion
  name lists with `nix eval`, not by trusting that the build passed.
- **Step 7:** a throwaway host with `my.role = "kiosk"`, no `users/munkien`
  import, no desktop. Its check must evaluate and its assertion names must
  include `tmpfs-root-*` and exclude `graphical-implies-sddm-*`.
- `nix flake check` clean, `pre-commit-check` clean.
- CI: `fleet-assertions` matrix in `.github/workflows/checks.yml` lists check
  names by hand — a new host adds a name that is not in that matrix. **The step-7
  kiosk would be checked by `nix flake check` but not by the `fleet-assertions`
  job.** Derive that matrix from the flake the same way `build-hosts` now is.
  This is a pre-existing gap, exposed by this work.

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
