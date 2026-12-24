{
  lib,
  config,
  inputs,
  pkgs,
  ...
}: {
  imports = [
    inputs.comin.nixosModules.comin
  ];

  # comin keeps its entire state — the bare clone of this repo, store.json,
  # gcroots — under /var/lib/comin. That path is HARDCODED upstream
  # (`state_dir = "/var/lib/comin"` in comin's nix/comin-config.nix) and is not
  # exposed as an option, so it cannot simply be pointed at /persist.
  #
  # The root filesystem here is tmpfs, so everything under /var/lib/comin is
  # discarded on every boot. The visible symptom was not an obvious one: comin
  # still ran and still advanced refs/remotes/origin/main, but the objects it
  # pointed at were gone, leaving
  #
  #   fatal: missing object <sha> for refs/remotes/origin/main
  #
  # after which every fetch failed. No host had deployed since the state was
  # last intact, and because comin's failure is silent there was nothing in the
  # journal to notice. (It logs to /var/lib/comin, which is itself wiped.)
  #
  # The fix is to bind-mount the real directory from /persist. The earlier
  # version of this module preserved "/persist/comin", which was a path comin
  # never used — so the rule matched an empty directory while the state it was
  # meant to protect lived somewhere else entirely.
  #
  # preserveAt already puts entries under /persist, so the path below is the
  # one *relative to that mount*: "/var/lib/comin" becomes
  # /persist/var/lib/comin. Writing "/persist/var/lib/comin" here produces
  # /persist/persist/var/lib/comin, and preservation binds that over the real
  # path — stacking a second, empty mount on top of the BindPaths entry below
  # and hiding it. That is exactly what happened on the first attempt.
  preservation = {
    preserveAt."/persist" = {
      directories = [
        "/var/lib/comin"
      ];
    };
  };

  systemd = {
    tmpfiles.rules = [
      "d /persist/var/lib/comin 0700 root root -"
    ];

    # BindPaths is a mount namespace entry, so this survives a read-only or
    # tmpfs root: the unit sees /var/lib/comin as a persistent directory
    # without anything else on the system having to know about it.
    services.comin.serviceConfig.BindPaths = ["/persist/var/lib/comin:/var/lib/comin"];

    # comin clones this repo over HTTPS. The repo is public, so no credentials
    # are needed for read access — but git still runs its authentication flow
    # when it cannot find stored credentials, and with no terminal attached it
    # falls back to reading /dev/console. On a headless host that blocks the
    # boot until someone presses Enter, which is how this was first noticed.
    #
    # GIT_TERMINAL_PROMPT=0 makes git fail immediately rather than prompt, and
    # GIT_ASKPASS=/bin/true answers any prompt that still reaches it with an
    # empty string. A credentials problem then becomes a recoverable comin
    # failure (Restart = "always" retries) instead of a boot that waits for a
    # keypress.
    services.comin.environment = {
      GIT_TERMINAL_PROMPT = "0";
      GIT_ASKPASS = "/bin/true";
    };
  };

  # `comin desktop` logs `level=error msg="unexpected type *protobuf.Event_…"`
  # for every agent event it has no notification for (Fetched, Log, …), so
  # dozens of times per minute. Still unhandled upstream, it has no log-level
  # option, and LogFilterPatterns= does not work in user services, so drop
  # those lines from its stderr. Everything else still reaches the journal.
  systemd.user.services.comin-desktop = lib.mkIf config.services.comin.desktop.enable {
    serviceConfig.ExecStart = let
      cfg = config.services.comin;
    in
      lib.mkForce (pkgs.writeShellScript "comin-desktop" ''
        set -o pipefail
        ${lib.getExe cfg.package} desktop --title ${lib.escapeShellArg cfg.desktop.title} 2>&1 \
          | ${lib.getExe pkgs.gnugrep} --line-buffered -v 'unexpected type'
      '');
  };

  services.comin = {
    enable = lib.mkDefault false;
    desktop = {
      enable = config.my.desktop.enable;
      title = "Comin Auto-update";
    };
    # comin prunes systemd-boot entries to this many on every deploy, so this,
    # not boot.loader.systemd-boot.configurationLimit, is what decides how far
    # back the boot menu reaches. The default is 3, i.e. three pushes and the
    # last known-good generation is gone. Kept equal to configurationLimit
    # (asserted in flake-parts/tests.nix).
    #
    # successful/any are deployment history, not boot entries: keep enough to
    # cover the boot entries and let any >= successful so failed deployments do
    # not displace successful ones (asserted alongside the boot limits).
    retention = {
      deployment_boot_entry_capacity = 30;
      deployment_successful_capacity = 30;
      deployment_any_capacity = 40;
    };
    # Verify SSH-signed commits before comin evaluates or deploys them. comin
    # checks the last commit of the selected ref against this allowed-signers
    # file (and only that commit, so a merge must itself be signed). The file
    # contains the owner's key and deliberately not GitHub's web-flow key or a
    # CI key: a leaked write token can push commits, but without the owner's key
    # comin logs "not signed", skips evaluation, and keeps the running system.
    sshAllowedSignersPath = "${../../keys/allowed_signers}";
    remotes = [
      {
        name = "origin";
        url = "https://github.com/munkien/nixos.git";
        # Hosts deploy from `deploy`, not `main`. `deploy` is only ever advanced
        # by the "promote" job in .github/workflows/checks.yml, after every
        # check on that commit of `main` has passed, so a red commit never
        # reaches a host. comin calls its primary branch "main" internally;
        # `name` is the git branch it tracks.
        branches.main.name = "deploy";
        # Disable comin's implicit `testing-${hostname}` branch. It would run
        # `switch --test` as root for any commit pushed to that ref, bypassing
        # the main -> CI -> deploy gate (and the branch ruleset only covers
        # `deploy`). Empty string tells comin not to look for a testing branch.
        branches.testing.name = "";
      }
    ];
  };
}
