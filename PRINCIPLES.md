# PRINCIPLES.md

How decisions get made in this repo, so that most of them do not need to be
asked. This is not a style guide and not a list of features. It exists because a
one-maintainer fleet with no staging gate has a specific failure mode: a
plausible-looking change that is locally tidy and globally wrong.

When something here conflicts with what seems obvious, this file wins unless
there is a written reason (an ADR) for the exception.

---

## 1. Decide, don't ask

Ask only when the answer would change what gets built **and** it cannot be
recovered by reading the repo.

- **Resolvable from the repo → decide.** If the answer is in a file, a commit, an
  ADR, or `nix eval`, go and get it. Do not ask a question the tree already
  answers.
- **A defensible default exists → take it, and say so.** State the default and
  the one-line reason. Do not block.
- **Genuinely a judgement call about your life → ask.** Which ports Matter
  commissioning should expose, whether to buy a machine, what the kiosk should
  *be for*. These are not mine to invent.
- **Risky and irreversible → ask.** Anything that can brick a running host, lose
  a secret, or rewrite history.

When in doubt: write down what you assumed, proceed, and flag it. An assumption
stated plainly is cheap to correct; a stalled turn is not.

---

## 2. Everything is declared

No imperative commands, no hand-edited `/etc`, no `nix-env -i`, no GUI clicks
that produce state. If a machine should be in some state, that state lives in
this repo and is reachable by evaluation.

Corollaries:

- **`flake.nix` is generated.** Never edit it; `nix run .#write-flake`.
- **`flake.lock` is a build artifact of intent**, but it is committed. Regenerate
  it with the flake-file pruner rather than by hand.
- **Secrets are declared too.** `age.rekey.hostPubkey` per host, secrets under
  `secrets/`; rekeying is one command (`agenix rekey -a`, also run by
  `just deploy`), not a ritual. It is not automatic.

---

## 3. Stateless root. State is a bug until proven otherwise

Both hosts already run a tmpfs `/`. Anything that needs to survive a reboot must
be preserved **explicitly** via `preservation.preserveAt."/persist"`.

- A new directory the system writes to is **not done** until it is either
  preserved deliberately or accepted as losing state on reboot.
- `/persist` must always be `neededForBoot`, and must always have at least one
  preservation rule. The fleet invariant suite enforces both — do not weaken it.
- UID/GID maps are preserved, and can be chattr-locked (`just protect-maps`).

---

## 4. The fleet is plural; the baseline is generic

Anything in the shared baseline must work on a host that is not a desktop, has
no interactive user, and may not be x86_64.

- **Never hardcode a username in shared modules.** `my.containers.user` is the
  only user-naming knob in the baseline, and it defaults to `null`.
- **Never hardcode a checkout path.** `my.flakeDir` is `null` by default and only
  configures `nh`; deployment does not depend on it.
- **Never assume a desktop.** `my.desktop.enable` defaults `false`.
- **Never assume a domain.** Hostnames come from options, not literals
  (`my.domain`, once it exists).
- **`hosts/<name>/` is the only place machine-specific facts live.** Hardware,
  disk layout, `facter.json`, host keys.

The test for any shared-module change: *would this still be correct on a kiosk
with no user?* If it needs a flag to undo it, the abstraction is wrong.

---

## 5. Exposure is declared in exactly one place

`my.services` is the single surface for "what can the network reach". A service
module holds configuration; the host declares exposure.

- A name in `my.services` is what makes a service reachable.
- Do not open firewall ports inside a service module. If a nixpkgs module sets
  `openFirewall = true` on its own (`caddy`, `glances`), record that in the host
  file rather than duplicating it.
- A `hostname` with nothing to proxy to fails an assertion. Do not remove that
  assertion; extend it.

---

## 6. Options are the interface; the option surface is fleet vocabulary

`my.*` options are the fleet's language for "what is this machine". They belong
in a small number of files, not next to whoever consumes them.

- **Declare options centrally** (`profile.nix`, `services.nix`). A host's profile
  must be describable by reading one place.
- **Enable is an option, not an import** — where the catalogue applies
  (ADR-0002). Importing a module must not be the same act as enabling a service.
- **Enable and expose stay separate.** A LAN-only service says "run, do not
  expose" without inventing a hostname.

---

## 7. Assertions over faith

Prefer an evaluation-time assertion to a comment that says "do not do this".
Assertions are cheap, run on every push, and catch the failure at the only moment
it is free to fix.

- **Guards for removed options are permanent.** `my.server.enable`,
  `my.graphical.enable` and friends have assertions so dead config cannot
  silently return. Do not delete a guard to make an error go away; fix the cause.
- **A guard must be negative-tested.** The first `containers-user-exists`
  assertion used `hasAttr`, which was circular — the module that configures
  containers itself creates the entry, so any name "exists". It now checks
  `isNormalUser`. A circular
  assertion passes forever and gives false confidence.
- **Prefer relationships over lists.** "Server services never reach the
  workstation" beats an exhaustive enumerations that must be edited on every
  intentional change.
- **Fail loudly at eval, not silently at runtime.** A host directory with no
  `platforms` entry must error, not vanish.

---

## 8. CI is the only gate, so CI must be trustworthy

`comin` follows the `deploy` branch on every host, and the only thing that moves
`deploy` is the `promote` job in `.github/workflows/checks.yml`, which
fast-forwards it to a commit of `main` after `nix flake check` and a real build
of every server have passed. (Before the `deploy` branch existed, hosts followed `main`
directly, so a red commit was deployed anyway and CI gated nothing.) There is no staging
environment, by deliberate choice. Automatic rollback is disabled (boot counting
cannot work alongside comin), so the fallback is manual rollback from the
systemd-boot menu. That makes CI the single thing standing between a typo and
every host.

- **The gate is only as strong as the branch rules.** Nothing on GitHub yet
  stops a direct push to `deploy`; see `docs/manual-steps.md`. Never push to
  `deploy` by hand.

- **A red check is never acceptable background noise.** If it is red for a
  reason nobody acts on, it stops being a gate. Fix it or remove it explicitly.
- **A gate that is host-blind is not a gate.** Checks must know which hosts
  exist, from the same source that defines them.
- **Hard gates are hard.** A red `main` is not deployed, and neither is
  anything pushed after it until `main` is green again. Do not merge with `flake-check` red
  and plan to fix it later.
- **Rollback is the safety net, not permission to be careless.** Manual rollback
  via the systemd-boot menu saves a boot; it does not save a secret, a lost
  write, or an hour.

---

## 9. Reject refactors that move complexity

The delete test: **does this make something disappear, or move it?**

- Two lists that must agree are worse than one list — unless the disagreement is
  *detected*, in which case they are one list with a check.
- A new layer that only renames existing concepts is not architecture.
- Prefer deepening an existing surface over adding a parallel one.
- If a refactor reopens a rejected ADR, argue why the earlier rejection does not
  apply to the new shape. Do not silently re-propose.

---

## 10. Leave a reason, not a TODO

- **`docs/TODO.md` stays short.** Items are deleted when done, not ticked. Anything
  not tied to a real symptom is dropped — a stale TODO sends the next reader at
  files that no longer exist.
- **Comment the reasoning, not the code.** "Bridged containers publish to a
  different host port, so `proxyPort` exists" is worth writing. `# set proxyPort`
  is not.
- **ADRs record what was rejected and why.** The alternative is re-litigating it
  every six months.
- **Mark staleness explicitly** rather than deleting history. Superseded, not
  erased.

---

## 11. Verify the claim before making it

This session produced four wrong numbers in a single document (26 vs 27
`my.desktop.enable` reads, 5 vs 6 `munkie.dk` literals, two wrong file
attributions, a wrong module count) and one wrong structural claim ("`git add -A`
would commit duplicate skills" — they were symlinks).

- **Count with a command, not from memory.** Then write the number.
- **Read the file you are about to describe.** "I checked rather than assumed"
  is not a virtue if the check came after the assertion.
- **Distinguish "verified" from "believed".** Say which one it is.
- **When you cannot distinguish two explanations, say so** rather than picking the
  flattering one.

---

## 12. Commit hygiene

- **Small, revertable steps.** One commit per coherent change; the message says
  *why*, the diff says what.
- **Whale is credited** with a `Co-authored-by:` trailer on commits it makes.
- **Pre-commit hooks are not skipped.** If `alejandra` or `statix` disagrees,
  the code changes, not the hook.
- **Never commit build outputs or machine-local state** (`result`, `.agents/`,
  tool skill roots, editor state).

---

## 13. Nix specifics worth not re-deriving

- **`boot.wipeRoot` does not exist.** Folklore.
- **Boot counting is real**: `boot.loader.systemd-boot.bootCounting`, and it needs
  systemd-boot (x86_64-only here). It is disabled in this fleet because it cannot
  work alongside comin; automatic rollback is disabled and manual rollback from
  the systemd-boot menu is the fallback.
- **`nixpkgs` is `nixos-unstable` and drifts.** Removed options become hard
  asserts (see `54fb204`: `journald.extraConfig`, `initrd.systemd.enable`).
  Expect it; port the options rather than pinning in a panic.
- **VM tests are blocked** by hardcoded disk UUIDs in `hosts/*/filesystem.nix`.

---

## 14. Platform support is either exercised or absent

A system listed in `systems` is a promise. Either prove it, or remove it and
record why.

- **A platform the flake cannot evaluate does not belong in `systems`.** In this
  repo that is any system where nixpkgs cannot bootstrap GHC (`check-flake-file`
  shells out to a Haskell tool) *or* where `nix-auto-follow` is unpublished
  (flake-file's prune-lock module needs it). The current exclusion list and both
  reasons live in `flake-parts/default.nix`; that comment is the only record.
- **A kept platform with no host should be exercised in CI.** `nix flake check`
  with no arguments only covers the runner's own system, so a declared platform
  with no job building it is dead weight that rots silently.
  **Known, accepted gap:** `aarch64-linux` and `aarch64-darwin` are in exactly
  this state by decision (2026-11-01). Exercising them honestly needs
  emulation or a native runner, because `nix flake check` *builds and runs*
  checks — it does not merely evaluate them. CI stays fast and unflaky until a
  host actually exists on the platform, at which point a native builder is
  justified by a real target rather than a hypothetical one. This is a
  deliberate exception, not an oversight; do not cite §14 as satisfied for
  these two platforms.
- **`systems` is not where a host's platform is decided.** Host platform comes
  from the `platforms` table in `flake-parts/hosts.nix`. `systems` governs
  flake-level per-system outputs.
- **Never prune a platform to make a gate green.** Prune it because the flake
  genuinely cannot support it, and say which dependency is missing. A silent
  prune is how support is lost without anyone deciding to drop it.

---

## When two principles collide

1. **Irreversibility wins.** Prefer the option you can undo.
2. **A working system beats a tidy one.** Do not restructure a running host as
   a side effect of another change.
3. **Say the conflict out loud.** "I chose X over Y because Z, and here is what
   it costs" is always acceptable. Silently picking one is not.
4. Never pass `--no-verify` or `-n` to `git commit`. If a pre-commit hook
   fails (the hooks are listed in `flake-parts/shell.nix`), read its output, fix
   the files, stage the fixes, and retry the commit.
