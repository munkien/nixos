# Todo

Kept short deliberately. Items are removed when done rather than ticked, and
anything not tied to a real symptom is dropped — a stale TODO costs more than
an empty one, because it sends the next reader at files that no longer exist.

## Open

- **Authelia WebAuthn patch is temporary.** Authelia is built locally with
  `packages/authelia-webauthn-algorithms.patch` (ES256 first, no ML-DSA/EdDSA)
  because Proton Pass 1.46 creates passkeys it cannot sign with
  (`AuthenticatorError(38)`). Remove the patch and switch back to the
  digest-pinned upstream image when Proton Pass 1.47.0 is available on AMO.

- **matterjs-server exposure is undeclared.** It runs with
  `network_mode = "host"` and opens no firewall ports. Matter commissioning
  normally needs 5540 (TCP+UDP) and mDNS 5353, but this was not verified against
  the container, so nothing was changed. Decide whether it should be reachable,
  then declare it under `my.services` like the others.

- **`my.services` vs `openFirewall`.** `caddy` sets `openFirewall = true` in
  its nixpkgs module and therefore owns its ports outside `my.services`. That
  is recorded in `hosts/server-home-1/default.nix`, but if the split ever
  causes confusion, pin its ports explicitly there and turn `openFirewall` off.

- **Secrets.** `agenix-rekey` is workable but the ergonomics are rough (`just
  deploy` rekeys everything). A secrets manager (Vault, SOPS, or agenix with
  fewer moving parts) was considered and remains unstarted. Not urgent — the
  current setup works and is documented.

## Rejected, with reasons

- **Dissolving the service import list.** See
  `docs/adr/0001-service-import-list.md` — the self-enabling variant needs the
  module imported for its option to exist (two lists that must agree), and the
  inferring variant is an infinite recursion.
