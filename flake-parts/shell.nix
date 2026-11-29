{inputs, ...}: {
  perSystem = {
    config,
    pkgs,
    system,
    ...
  }: {
    checks.pre-commit-check = inputs.git-hooks.lib.${system}.run {
      src = ../.;
      hooks = {
        alejandra.enable = true;
        deadnix.enable = true;
        statix.enable = true;
        check-symlinks.enable = true;
        ripsecrets.enable = true;

        # A lockfile with conflict markers stops *every* flake operation with a
        # JSON parse error, so it breaks all hosts at once. Commit b036a9c did
        # exactly that with flake.lock (see the matching assertion in
        # tests.nix). The Nix-level check cannot be the only guard: nix must
        # parse flake.lock before it can evaluate any check, so a corrupt lock
        # makes `nix flake check` die with the very error it is meant to
        # report. This hook runs on the raw file, before the lock is ever
        # loaded, and fails the commit instead.
        validate-lockfile = {
          enable = true;
          name = "flake.lock parses as JSON";
          entry = "${pkgs.python3}/bin/python3 ${../lib/check-lockfile.py}";
          files = "\\.lock$";
          pass_filenames = true;
          language = "system";
        };
      };
    };

    devShells.default = pkgs.mkShell {
      inherit (config.checks.pre-commit-check) shellHook;
      buildInputs =
        config.checks.pre-commit-check.enabledPackages
        ++ [
          config.agenix-rekey.package
        ];
    };
  };
}
