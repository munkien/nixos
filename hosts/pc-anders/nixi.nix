# nixi: an AI agent for managing NixOS systems (TUI + web UI, bring your own LLM).
#
# Exposed as a plain CLI. Upstream also ships a `nixosModules.default` that runs
# the web daemon as a systemd service — that is deliberately not used here, so
# nothing listens on a port and no daemon is started; run `nixi` from a terminal
# when wanted.
#
# Upstream's `packages.<system>.default` does NOT build. Its flake.nix has
# `vendorHash = null` with a comment admitting it is a placeholder ("After first
# build, replace this with the actual hash from the error"), and the source has
# no `vendor/` directory. `vendorHash = null` makes buildGoModule use
# `-mod=vendor`, so it always fails with "inconsistent vendoring ... is
# explicitly required in go.mod, but not marked as explicit in vendor/modules.txt".
#
# So the derivation is re-called here against this repo's pkgs with the real
# vendor hash, the same approach flake-parts/hosts.nix takes for claude-desktop.
# Re-compute the hash when the input is bumped:
#     nix build --impure --expr '(builtins.getFlake "<nixi>").packages.x86_64-linux.default'
# and read the `got:` value from the hash mismatch, or simply set vendorHash to
# nixpkgs' `lib.fakeHash` and copy the reported hash.
{
  inputs,
  pkgs,
  ...
}: let
  nixi = pkgs.buildGoModule {
    pname = "nixi";
    version = "0.1.0";
    src = inputs.nixi;

    # Real hash for inputs.nixi at rev 3cb8fb6105a72c95876b4c0c139bad846424d1a5.
    vendorHash = "sha256-iVTxtvzsQUyW7TrqOBcvVPHRVND5fNS/RaSuSNLL0XI=";

    # Mirrors upstream's ldflags, including the version stamp.
    ldflags = [
      "-s"
      "-w"
      "-X main.version=0.1.0"
    ];

    meta = {
      description = "AI agent for managing NixOS systems";
      homepage = "https://nixi.sh";
      license = pkgs.lib.licenses.agpl3Plus;
      mainProgram = "nixi";
    };
  };
in {
  environment.systemPackages = [nixi];
}
