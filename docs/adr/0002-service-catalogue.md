# ADR-0002: A declarative service catalogue supersedes the bare import list

**Status:** Proposed. Decision 4 is implemented: Gatus derives its endpoints
from `my.services`, and the MQTT broker's listener and its Nix-configured
clients (zigbee2mqtt, ebusd, frigate, ialarm2mqtt) read the port from
`my.services.mosquitto` through `common/services/mqtt-broker.nix`. The other
decisions are not implemented. The Context below describes the hardcoded
endpoints as they were when this was written.
**Date:** 2026-11-01
**Supersedes:** ADR-0001 (partially)

## Context

ADR-0001 rejected converting service modules into self-enabling modules driven
by host option flags, and kept the explicit import list in
`hosts/<name>/default.nix` as the mechanism for "which services does this host
run?". Its reasons were sound against the two designs it examined.

Two things have changed since.

**The fleet is about to grow a host with different requirements.** The next
machine is a kiosk: no interactive user, no desktop, no services. Under the
current structure a host imports a single directory (`modules/nixos/`) that
contains `desktop.nix`, `gaming.nix` and `wifi.nix`, and opts out by setting
flags. A kiosk's minimality is therefore an assertion about flags rather than a
property of its imports, and a reader cannot tell what a host *is* without
tracing what every imported module does with every flag.

**Service modules are not isolable.** `common/services/gatus.nix` hardcodes
`http://localhost:5000` and `tcp://localhost:1883` — the addresses of Frigate
and Mosquitto — without declaring any dependency on them. On a host that runs
Gatus but not Frigate, Gatus silently monitors a dead endpoint. ADR-0001
observed this ("`zigbee2mqtt.nix` hardcodes `mqtt://127.0.0.1:1883`") and
concluded there was "no inter-module dependency graph to encode". That
conclusion was about *modules*, and it is correct. It does not follow that
there is no dependency to encode: there is a real runtime dependency on another
host's *service*, currently expressed as a magic literal.

## Decision

Adopt a service catalogue.

1. **Enablement and exposure are both options, not import semantics.**
   `my.services.<name>` gains `enable`, alongside the existing `ports`,
   `udpPorts`, `hostname` and `proxyPort`. A service module contributes its
   configuration under `lib.mkIf cfg.enable` and never sets its own enable.

2. **A registry maps name to module path.** An attrset
   `serviceModules = { gatus = ./gatus.nix; ... }` lives next to
   `common/services/`. Hosts obtain the modules they need from the registry.

3. **The per-host import list is retained, but is no longer the enable
   mechanism.** A host still imports the modules it runs; `enable` then decides
   whether their configuration applies. An assertion fails when a registry
   name is imported without a matching `enable`, and when `enable` is set for a
   module the host did not import.

4. **Cross-service references are config reads.** A service that monitors or
   talks to another reads `my.services.<other>`, not a literal address.

5. **Fleet-wide and opt-in split.** `modules/nixos/` keeps only what every host
   needs; `desktop`, `gaming`, `wifi` and the container stack become modules
   imported by name. `my.desktop.enable` stops being load-bearing.

6. **The domain becomes one option.** A single `my.domain` replaces the
   hardcoded `munkie.dk` occurrences.

## Why this is not what ADR-0001 rejected

ADR-0001 examined two designs. It rejected the **safe variant** because a
module cannot offer `my.services.<name>.enable` unless imported, giving "two
lists that must agree". It rejected the **inferring variant** because
deriving an option from state that state itself sets is infinite recursion.

This design is neither. It keeps the import list (ADR-0001's requirement) and
separates the two concerns ADR-0001 conflated:

- *Is the module present?* — import list, unchanged, still greppable.
- *Does it contribute configuration?* — `enable`, defaulting to `false`.

The "two lists that must agree" objection becomes a **detected** condition
rather than a silent one: an import with no `enable` and an `enable` with no
import are both eval errors with a message naming the service. ADR-0001's
concern was that the disagreement would go unnoticed; that is addressed
directly.

ADR-0001's third reason — "six of fourteen service modules have no `enable`
flag, converting them would be pure addition" — remains true and is accepted as
known cost. The benefit is that `enable` becomes uniform, so host files do not
have to encode per-service knowledge about which modules happen to have a flag.

The recursion hazard is avoided because nothing infers `enable`; it is always
set explicitly by a host, defaulting to `false`.

## Consequences

- A host file answers "what is this machine" by its imports and its `my.*`
  block, without requiring knowledge of what unimported modules would have done.
- Adding the kiosk becomes: import almost nothing, declare no services. Its
  minimality is structural.
- A service can be enabled without being exposed, and vice versa, expressed in
  one block and one vocabulary.
- `gatus` stops silently monitoring dead endpoints; it monitors what the host
  actually declares.
- Cost: one line of `enable` per service per host that runs it.
- Cost: ~14 modules need an `mkIf cfg.enable` wrapper and a declared option.
- Cost: ADR-0001's "future architecture reviews should not re-propose this"
  no longer applies; this ADR reopens the question with a shape ADR-0001 did
  not consider.

## Alternatives considered

- **Collapse `enable` into exposure.** Rejected: a LAN-only service would have
  to express "run, do not expose" through a `hostname`-shaped null, and the two
  decisions would become indistinguishable in host files.
- **Drop the import list, rely solely on the registry.** Rejected for now: it
  makes a registry typo mean "service silently absent" rather than an eval
  error. Revisit once the registry is proven by the kiosk.
- **Split directories only, no catalogue.** Rejected: it moves files while
  leaving `gatus.nix` hardcoding another service's address, so the isolation
  goal is not met.
- **Per-host service sets via `import-tree` over `common/services` with
  guards.** Rejected in ADR-0001 and still rejected: every service's code is
  present on every host, and option collisions become possible.
