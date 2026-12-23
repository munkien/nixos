{inputs, ...}: let
  # `flakeExposed` includes platforms that cannot evaluate this flake's checks
  # at all, for two independent reasons:
  #
  #   1. `check-flake-file` shells out to flake-file (Haskell), so nixpkgs must
  #      be able to bootstrap GHC there.
  #   2. `flake-file`'s prune-lock module depends on `nix-auto-follow`, which is
  #      only published for x86_64-linux, aarch64-linux and aarch64-darwin.
  #
  # Either one makes `nix flake check --all-systems` fail — a red gate for a
  # reason nobody can act on, which stops it being a gate. Pruning `systems`
  # removes those checks rather than leaving them permanently red.
  #
  # Verified: x86_64-linux, aarch64-linux and aarch64-darwin build
  # `check-flake-file`; i686-linux has GHC but no `nix-auto-follow`
  # (`attribute 'i686-linux' missing` at prune-lock/nix-auto-follow.nix:13), and
  # riscv64-linux is the same. Re-check when nixpkgs or nix-auto-follow gain
  # platforms — this list is the only record of why each is absent.
  unsupportedChecks = [
    "armv6l-linux"
    "armv7l-linux"
    "i686-linux"
    "powerpc64le-linux"
    "riscv64-linux"
    "x86_64-freebsd"
  ];
in {
  # 1. Explicitly define all inputs
  flake-file.inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };
    flake-file.url = "github:vic/flake-file";
    quadlet-nix.url = "github:SEIAROTg/quadlet-nix";

    # Declared explicitly because flake-file generates flake.nix from this set.
    # Previously this input existed only as a side effect of importing
    # flakeModules.nix-auto-follow; dropping that module (see the imports block
    # below) would otherwise delete the input from flake.nix. prune-lock needs
    # the input even though the module is gone.
    nix-auto-follow = {
      url = "github:fzakaria/nix-auto-follow";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-hardware = {
      url = "github:NixOS/nixos-hardware/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    preservation.url = "github:WilliButz/preservation";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agenix = {
      url = "github:ryantm/agenix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agenix-rekey = {
      url = "github:oddlama/agenix-rekey";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    agenix-shell = {
      url = "github:aciceri/agenix-shell";
      inputs.nixpkgs.follows = "nixpkgs";
      # agenix-shell pulls its own flake-parts, which brings a second
      # nixpkgs-lib. Following ours removes the duplicate node entirely.
      inputs.flake-parts.follows = "flake-parts";
    };
    home-manager = {
      url = "github:nix-community/home-manager/master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-flatpak.url = "github:gmodena/nix-flatpak";
    antigravity-nix = {
      url = "github:jacopone/antigravity-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixvim = {
      url = "github:nix-community/nixvim";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    git-hooks = {
      url = "github:cachix/git-hooks.nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    import-tree.url = "github:denful/import-tree";
    comin = {
      url = "github:nlewo/comin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Follows the flake's own nixpkgs instead of pinning a second copy.
    claude-desktop = {
      url = "github:k3d3/claude-desktop-linux-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # nixi: an AI agent for managing NixOS systems (TUI + web UI, bring your own
    # LLM). Upstream lives on Codeberg, not GitHub. Only `packages.<system>.default`
    # is exposed as a plain CLI; it also ships a `nixosModules.default` web-daemon
    # service, which is deliberately not used here — pc-anders takes the binary.
    # `inputs.nixpkgs.follows` keeps it on the fleet's nixpkgs instead of adding a
    # second one, matching the claude-desktop entry above.
    nixi = {
      url = "git+https://codeberg.org/ewrogers/nixi";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Paseo ships the daemon as a buildNpmPackage whose npmDepsHash is generated
    # against its own nixpkgs. Deliberately *not* following the fleet's nixpkgs:
    # a different fetchNpmDeps revision can change the hash, which would turn
    # `nix run github:getpaseo/paseo` (known to build) into a rebuild against an
    # untested tree. The cost is one extra nixpkgs node in flake.lock.
    paseo.url = "github:getpaseo/paseo";
    # BedrockOnLinux runs the Windows (GDK) edition of Minecraft Bedrock via
    # WineGDK/Xodus, so it uses the Microsoft Store licence instead of Google
    # Play. Only packages.x86_64-linux.default is used.
    bedrock-on-linux = {
      url = "github:Wyze3306/BedrockOnLinux";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Nix packaging helpers for Forge WebUI (fixed Python dependency set from a
    # pinned upstream checkout). The ROCm package itself lives in
    # packages/image-generation.nix so it is built against this repo's nixpkgs.
    stable-diffusion-webui-nix = {
      url = "github:Janrupf/stable-diffusion-webui-nix/main";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  # Strip only the platforms that cannot run the flake-file check; the rest keep
  # their full check suite.
  systems = builtins.filter (s: !(builtins.elem s unsupportedChecks)) inputs.nixpkgs.lib.systems.flakeExposed;

  imports = [
    inputs.flake-file.flakeModules.default

    # NOT flakeModules.nix-auto-follow. That module rewrites flake.lock as a
    # side effect of *evaluating* the flake, and it writes the opposite of what
    # check-flake-file's prune-lock wants: the module normalises
    # flake-parts_2.nixpkgs-lib back to "nixpkgs-lib", while prune-lock (and
    # therefore the check) requires the deduplicated "nixpkgs-lib_2".
    #
    # The two can never agree, so any lockfile satisfying the check is rewritten
    # on the next evaluation. Against a normal worktree that looks like a
    # perpetual dirty lock; against a read-only clone it is fatal:
    #
    #   error: cannot write modified lock file of flake
    #   'git+file:///var/lib/comin/repository?rev=...' (use --no-write-lock-file to ignore)
    #
    # which is exactly how comin's bare clone failed to deploy. Dropping the
    # module removes the write; check-flake-file still enforces flattening, so
    # no coverage is lost — it is verified by
    # `nix run github:fzakaria/nix-auto-follow -- --check flake.lock` instead
    # (documented in the README).
    #
    # The `nix-auto-follow` *input* stays: prune-lock depends on it.
    inputs.agenix-rekey.flakeModule
    inputs.agenix-shell.flakeModules.default
    inputs.home-manager.flakeModules.home-manager

    # The modular handoffs
    ./hosts.nix
    ./shell.nix
    ./tests.nix
  ];
}
