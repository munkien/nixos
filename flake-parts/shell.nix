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

        # Conflict markers in any text file, not just flake.lock (which has its
        # own hook below because a corrupt lock is fatal to every host).
        check-merge-conflicts.enable = true;

        # The limit is set by the largest file already in the tree,
        # users/munkien/default-wallpaper.jpg at 4993 KB; the next largest is a
        # facter.json at 190 KB. The hook's own default of 500 KB would reject
        # the wallpaper.
        check-added-large-files = {
          enable = true;
          args = ["--maxkb=5120"];
        };

        # Lints .github/workflows. The promote job there is what gates the
        # `deploy` branch every host follows, so a workflow that silently does
        # not parse is a deploy-path failure, not a cosmetic one.
        actionlint.enable = true;

        # A lockfile with conflict markers stops *every* flake operation with a
        # JSON parse error, so it breaks all hosts at once. Commit b036a9c did
        # exactly that with flake.lock. A Nix-level check cannot guard this: nix
        # must parse flake.lock before it can evaluate any check, so a corrupt
        # lock makes `nix flake check` die with the very error it would be
        # meant to report. This hook runs on the raw file, before the lock is
        # ever loaded, and fails the commit instead.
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
