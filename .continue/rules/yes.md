# NixOS Project Rules & Guidelines

## General Principles
- **Declarative First:** Every system configuration, package, service, and user setting must be declared via Nix. Avoid imperative commands, manual edits, or GUI configurations.
- **Flakes & Modules:** Use Nix Flakes as the entry point. Structure configurations using modular NixOS modules (`imports`) and flake outputs.
- **Formatting:** Keep all `.nix` files formatted using `alejandra` (enforced by the pre-commit hooks in `flake-parts/shell.nix`). Indentation must use spaces, not tabs.

## System Architecture
- **State & Persistence:** The root filesystem is a tmpfs; anything that must survive a reboot is declared with `preservation` under `/persist`. Disk layouts live in `hosts/<name>/filesystem.nix`.
- **Services:** Implement services via native NixOS options or containerized solutions using Podman Quadlets rather than raw Docker commands.
- **Home Manager:** Manage user environments, dotfiles, and user-level packages declaratively via Home Manager (integrated as a NixOS module or standalone flake).

## Code Style & Anti-Patterns
- **No One-off Commands:** Do not suggest `nix-env -i`, imperative `systemctl` adjustments, or manual file edits inside `/etc` as solutions unless explicitly required for temporary debugging.
- **Explicit Options:** Prefer strongly typed module options over raw strings or unconstrained `mkOption` definitions where possible.
- **Pinning Inputs:** Always lock flake inputs in `flake.lock`. Update inputs intentionally via `nix flake update`.

# Dependencies
The flake inputs are declared in `flake-parts/default.nix` (`flake.nix` is generated from it; never edit `flake.nix` by hand). Read that file for the current list instead of relying on a copy here.
