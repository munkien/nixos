# Fleet configuration assertions.
#
# These are evaluation-level checks: they inspect the fully evaluated
# `nixosConfigurations.<host>.config` and assert invariants the fleet relies on.
# They do not boot anything, so they run in seconds and are cheap enough to gate
# every push.
#
# Why not VM tests (`pkgs.testers.runNixOSTest`)? Both hosts hardcode real disk
# UUIDs and bcachefs multi-device pools in `hosts/*/filesystem.nix`, so a VM
# cannot boot them as written. VM boot tests are a follow-on to decoupling the
# disks, not something that can be bolted on here. See README "Tests".
#
# Assertion style: prefer *relationships* ("server services never reach the
# workstation") over exhaustive service lists, so intentional config changes do
# not require editing this file. Explicit lists are used only where a specific
# regression is worth guarding.
{inputs, ...}: let
  lib = inputs.nixpkgs.lib;

  hosts = inputs.self.nixosConfigurations;

  # Run a list of {name, ok, message} assertions. On failure, throw with a
  # readable report; on success, produce no derivation work.
  mkAssertionCheck = pkgs: name: assertions: let
    failures = builtins.filter (a: !a.ok) assertions;
    report = lib.concatMapStringsSep "\n" (a: "  - ${a.name}: ${a.message}") failures;
  in
    if failures == []
    then pkgs.runCommand "fleet-assertions-${name}" {} "touch $out"
    else throw "Fleet assertion failures (${name}):\n${report}";

  assertTrue = name: ok: message: {inherit name ok message;};

  # Where every host deploys from. `deploy` is advanced only by CI, from green
  # commits on `main`; see modules/nixos/comin.nix.
  cominRemoteUrl = "https://github.com/munkien/nixos.git";
  cominBranch = "deploy";

  # Floor for how many boot entries comin keeps. Its default is 3, which is
  # three pushes until the last known-good generation is gone.
  minBootEntries = 10;

  # ---------------------------------------------------------------------------
  # Fleet-wide invariants: must hold on every host.
  # ---------------------------------------------------------------------------
  fleetInvariants = hostName: cfg: [
    (assertTrue "tmpfs-root-${hostName}" (cfg.fileSystems."/".fsType == "tmpfs") ''
      Expected a tmpfs root ("/"), found fsType = "${cfg.fileSystems."/".fsType}".
      A persistent root silently reintroduces state that is not declared in Nix.
    '')

    (assertTrue "persist-is-needed-for-boot-${hostName}" (cfg.fileSystems."/persist".neededForBoot == true) ''
      "/persist" must exist and be neededForBoot; otherwise preservation rules
      are applied to a mount that is not available when they run.
    '')

    (assertTrue "persist-is-preserved-${hostName}" (builtins.elem "/persist" (builtins.attrNames cfg.preservation.preserveAt)) ''
      Expected a preservation.preserveAt."/persist" rule set, found none.
    '')

    (assertTrue "persist-root-owned-${hostName}" (
        builtins.any (r: lib.hasPrefix "d /persist 0755 root root" r) cfg.systemd.tmpfiles.rules
      ) ''
        /persist must be declared root:root 0755 in systemd.tmpfiles.rules.
        An unprivileged owner can rename top-level preserved state that root
        services later trust.
      '')

    (assertTrue "preserve-dirs-nonempty-${hostName}" (cfg.preservation.preserveAt."/persist".directories != []) ''
      /persist has no preserved directories. On tmpfs root this means, for
      example, /var/lib/nixos (uid/gid maps) and the journal are lost each boot.
    '')

    (assertTrue "ssh-no-password-auth-${hostName}" (cfg.services.openssh.settings.PasswordAuthentication == false) ''
      SSH password authentication must stay disabled fleet-wide.
    '')

    (assertTrue "ssh-no-root-login-${hostName}" (cfg.services.openssh.settings.PermitRootLogin == "no") ''
      SSH root login must stay disabled.
    '')

    (assertTrue "tailscale-enabled-${hostName}" (cfg.services.tailscale.enable == true) ''
      Tailscale is the fleet's transport for off-LAN access and must be enabled.
    '')

    (assertTrue "comin-enabled-${hostName}" (cfg.services.comin.enable == true) ''
      comin is the deploy mechanism (hosts self-deploy from the `deploy` branch).
      A host without comin will not receive configuration updates.
    '')

    # Only the first remote is checked: it is the one comin treats as primary.
    # comin names its primary branch "main" internally; `branches.main.name` is
    # the git branch that slot actually tracks.
    (assertTrue "comin-tracks-gated-deploy-branch-${hostName}" (
        let
          remotes = cfg.services.comin.remotes;
          first = builtins.head remotes;
        in
          remotes
          != []
          && first.url == cominRemoteUrl
          && first.branches.main.name == cominBranch
      ) ''
        Expected the first comin remote to be ${cominRemoteUrl} tracking branch
        "${cominBranch}", found: ${
          if cfg.services.comin.remotes == []
          then "no remotes"
          else let
            first = builtins.head cfg.services.comin.remotes;
          in "${first.url} tracking \"${first.branches.main.name}\""
        }.
        Hosts must not follow `main` directly: only `deploy` is gated by CI (the
        promote job advances it after every check on that commit has passed), so
        a host tracking `main` would deploy red commits unattended.
      '')

    # comin defaults to also following `testing-${hostname}` and running
    # `switch --test` on it. That ref is not touched by the promote job and is
    # not covered by the deploy ruleset, so any push to it would bypass the
    # CI gate and reach the host as root. Disable it explicitly.
    (assertTrue "comin-no-testing-branch-${hostName}" (
        let
          remotes = cfg.services.comin.remotes;
          first = builtins.head remotes;
        in
          remotes
          != []
          && first.branches.testing.name == ""
      ) ''
        Expected the first comin remote to disable its testing branch with
        branches.testing.name = "", found: ${
          if cfg.services.comin.remotes == []
          then "no remotes"
          else "\"${(builtins.head cfg.services.comin.remotes).branches.testing.name}\""
        }.
        comin otherwise follows testing-${hostName} by default, which bypasses
        the main -> CI -> deploy gate and has no branch ruleset.
      '')

    # Without a trust anchor comin evaluates and switches to any commit on its
    # tracked ref, signed or not. A leaked GitHub token could then deploy as
    # root without the owner's signing key. comin supports both SSH and GPG;
    # either one configured enables verification.
    (assertTrue "comin-verifies-commit-signatures-${hostName}" (
        cfg.services.comin.sshAllowedSignersPath
        != null
        || cfg.services.comin.gpgPublicKeyPaths != []
      ) ''
        services.comin has no commit signature verification configured
        (sshAllowedSignersPath is null and gpgPublicKeyPaths is empty).
        comin would build and activate as root whatever commit is on its
        tracked branch, including an unsigned commit pushed with a leaked
        token. Set sshAllowedSignersPath = keys/allowed_signers in
        modules/nixos/comin.nix.
      '')

    (assertTrue "nix-unfree-${hostName}" (cfg.nixpkgs.config.allowUnfree == true) ''
      allowUnfree is expected fleet-wide.
    '')

    # `my.flakeDir` is only used to configure `nh`. It is null on hosts with no
    # local checkout, so the meaningful invariant is that a declared path is
    # absolute and actually exists in the store, not that it is set.
    (assertTrue "flakeDir-sane-${hostName}" (
        cfg.my.flakeDir
        == null
        || (lib.hasPrefix "/" cfg.my.flakeDir)
      ) ''
        my.flakeDir must be null (no local checkout) or an absolute path.
        A relative path would make `nh` unusable.
      '')

    # `users.mutableUsers = true` combined with a tmpfs root is a known trap:
    # /etc is ephemeral, so imperative user/password changes vanish on reboot
    # and can leave a host unloggable.
    (assertTrue "stateless-root-requires-immutable-users-${hostName}" (cfg.users.mutableUsers == false) ''
      tmpfs root requires users.mutableUsers = false. With mutable users, password
      and group changes are written to the ephemeral /etc and are lost on reboot.
    '')

    (assertTrue "systemd-boot-editor-disabled-${hostName}" (cfg.boot.loader.systemd-boot.editor == false) ''
      systemd-boot editing must stay disabled: it lets anyone at the console
      boot with init=/bin/sh.
    '')

    (assertTrue "sysrq-restricted-${hostName}" (builtins.elem cfg.boot.kernel.sysctl."kernel.sysrq" [0 176]) ''
      kernel.sysrq should be restricted to sync/remount-ro/reboot (176) or 0,
      not left at 1.
    '')

    (assertTrue "nix-trusted-users-root-only-${hostName}" (lib.all (u: u == "root") cfg.nix.settings.trusted-users) ''
      Only root may be a Nix trusted-user; @wheel can override sandbox and
      substituter settings, which is root-equivalent.
    '')

    (assertTrue "tailscale0-not-trusted-${hostName}" (!(builtins.elem "tailscale0" cfg.networking.firewall.trustedInterfaces)) ''
      tailscale0 must not be a trusted interface; open only the ports that
      should be reachable over the tailnet (including my.services tailnetPorts).
    '')

    (assertTrue "nix-build-parallelism-bounded-${hostName}" (
        cfg.nix.settings.max-jobs == 4 && cfg.nix.settings.cores == 6
      ) ''
        Expected bounded Nix build parallelism (max-jobs = 4, cores = 6).
        Leaving max-jobs at "auto" lets a local build saturate every core and
        freeze the desktop.
      '')

    (assertTrue "nix-daemon-memory-capped-${hostName}" (
        cfg.systemd.services.nix-daemon.serviceConfig.MemoryHigh
        == "20G"
        && cfg.systemd.services.nix-daemon.serviceConfig.MemoryMax == "24G"
      ) ''
        Expected nix-daemon to have MemoryHigh = "20G" and MemoryMax = "24G".
        Without a memory cap a build can push the whole system into swap.
      '')

    (assertTrue "earlyoom-enabled-${hostName}" (
        cfg.services.earlyoom.enable
        && cfg.services.earlyoom.freeMemThreshold == 5
        && cfg.services.earlyoom.freeSwapThreshold == 10
      ) ''
        earlyoom must stay enabled with freeMemThreshold = 5 and
        freeSwapThreshold = 10, so a runaway build or game is killed before
        memory pressure freezes the desktop.
      '')

    (assertTrue "zram-enabled-${hostName}" (
        cfg.zramSwap.enable && cfg.zramSwap.memoryPercent == 100
      ) ''
        zramSwap must stay enabled at memoryPercent = 100 so memory pressure
        swaps into RAM-backed compression instead of stalling.
      '')

    (assertTrue "journald-sized-${hostName}" (
        cfg.services.journald.settings.Journal.SystemMaxUse == "1G"
      ) ''
        services.journald.settings.Journal.SystemMaxUse must be 1G so lockup
        history is not lost to the old 200M cap.
      '')
  ];

  # ---------------------------------------------------------------------------
  # Storage: bcachefs pools must keep scrub and deliberate replication.
  # ---------------------------------------------------------------------------
  storageInvariants = hostName: cfg: let
    usesBcachefs = lib.any (fs: fs.fsType == "bcachefs") (builtins.attrValues cfg.fileSystems);

    # The two hosts configure bcachefs differently — pc-anders through its
    # delayed systemd service, server-home-1 through its activation script — so
    # inspect whichever declaration this host actually generates. That is the
    # nearest evaluation-level proof that the replication policy reaches the
    # host; a runtime check still needs `bcachefs fs usage` on the machine.
    bcachefsConfig =
      (cfg.systemd.services.bcachefs-infrastructure.script or "")
      + (cfg.system.activationScripts.bcachefs-infrastructure.text or "");
  in [
    (assertTrue "bcachefs-scrub-enabled-${hostName}" (
        !usesBcachefs
        || (cfg.services.bcachefs.autoScrub.enable
          && cfg.services.bcachefs.autoScrub.fileSystems != [])
      ) ''
        A bcachefs filesystem is mounted but services.bcachefs.autoScrub is not
        enabled for it (fileSystems/interval alone do nothing). Without scrub,
        checksum errors sit unnoticed until a read fails. See
        hosts/*/filesystem.nix.
      '')

    (assertTrue "bcachefs-replication-declared-${hostName}" (
        !usesBcachefs
        || (lib.hasInfix "--metadata_replicas=2" bcachefsConfig
          && lib.hasInfix "--data_replicas=2" bcachefsConfig
          && lib.hasInfix "--data_replicas=1" bcachefsConfig)
      ) ''
        bcachefs is mounted but the generated infrastructure config does not
        declare the replication policy (metadata replicas 2, data replicas 2
        for durable subvolumes, 1 for disposable ones). Without it new data
        falls back to the default single replica and one disk failure can lose
        the pool. See hosts/*/filesystem.nix.
      '')
  ];

  # ---------------------------------------------------------------------------
  # Desktop relationship: graphical hosts get a display manager, headless do not.
  # ---------------------------------------------------------------------------
  desktopInvariants = hostName: cfg: [
    (assertTrue "graphical-implies-sddm-${hostName}" (
        cfg.my.desktop.enable -> cfg.services.displayManager.sddm.enable
      ) ''
        my.desktop.enable is true but services.displayManager.sddm.enable is false.
      '')

    (assertTrue "graphical-implies-plasma-${hostName}" (
        cfg.my.desktop.enable -> cfg.services.desktopManager.plasma6.enable
      ) ''
        my.desktop.enable is true but services.desktopManager.plasma6.enable is false.
      '')

    (assertTrue "gaming-implies-desktop-${hostName}" (
        cfg.my.gaming.enable -> cfg.my.desktop.enable
      ) ''
        my.gaming.enable = true without my.desktop.enable = true. The gaming stack
        assumes a graphical session.
      '')
  ];

  # Assertions that happen to concern the desktop stack but must hold on *every*
  # host. `headless-has-no-display-manager` protects non-desktop hosts from
  # silently acquiring a display stack; scoping it to role "desktop" would
  # disable it on exactly the hosts it guards. It lives here rather than in
  # `desktopInvariants` for that reason.
  graphicalExclusionInvariants = hostName: cfg: [
    (assertTrue "headless-has-no-display-manager-${hostName}" (
        cfg.my.desktop.enable || !cfg.services.displayManager.sddm.enable
      ) ''
        services.displayManager.sddm.enable is true on a host with
        my.desktop.enable = false. Headless hosts should not pull in a display stack.
      '')
  ];

  # `my.role` and `my.desktop.enable` are two descriptions of the same machine,
  # so they can drift. A host declaring role "desktop" while not being a desktop
  # gets desktop invariants applied to a machine that is not one; the reverse
  # (a "server" that is a desktop) silently drops the desktop invariants. One
  # direction is a real error and is asserted here.
  #
  # The converse is deliberately NOT asserted: a kiosk is expected to differ.
  # It may run a graphical session without being a desktop, which is precisely
  # why role is declared rather than inferred from `my.desktop.enable`.
  roleInvariants = hostName: cfg: [
    (assertTrue "desktop-role-implies-desktop-enable-${hostName}" (
        cfg.my.role != "desktop" || cfg.my.desktop.enable
      ) ''
        my.role = "desktop" but my.desktop.enable = false. The desktop invariant
        group would be applied to a host that is not a desktop. Either set
        `my.desktop.enable = true` or change `my.role`.
      '')
  ];

  # ---------------------------------------------------------------------------
  # Rollback safety: manual fallback.
  #
  # Automatic Boot Assessment (bootCounting) and the boot health gate were
  # removed: boot counting never worked on comin-managed hosts because comin
  # prunes boot entries to deploymentBootEntryCapacity, deleting the entry
  # LoaderBootCountPath points at and making systemd-bless-boot fail. See the
  # long note in modules/nixos/boot.nix. Choosing an older generation from the
  # systemd-boot menu is the manual rollback path, so the invariants below
  # assert that path stays available and boot counting does not return.
  # ---------------------------------------------------------------------------
  rollbackInvariants = hostName: cfg: let
    bootEntryCapacity = cfg.services.comin.retention.deployment_boot_entry_capacity;
    successfulCapacity = cfg.services.comin.retention.deployment_successful_capacity;
    anyCapacity = cfg.services.comin.retention.deployment_any_capacity;
    configurationLimit = cfg.boot.loader.systemd-boot.configurationLimit;
  in [
    # comin's capacity, not configurationLimit, is the binding limit: comin
    # prunes systemd-boot entries down to it on every deploy, whatever
    # configurationLimit says.
    (assertTrue "boot-menu-retains-generations-${hostName}" (
        bootEntryCapacity >= minBootEntries
      ) ''
        services.comin.retention.deployment_boot_entry_capacity is ${toString bootEntryCapacity}, below ${toString minBootEntries}.
        comin prunes systemd-boot entries to this number on every deploy, so it,
        not boot.loader.systemd-boot.configurationLimit, decides how far back the
        boot menu reaches. That menu IS the manual rollback path; with comin's
        default of 3, three pushes remove the last known-good generation.
      '')

    (assertTrue "boot-entry-limits-agree-${hostName}" (
        configurationLimit == bootEntryCapacity
      ) ''
        boot.loader.systemd-boot.configurationLimit (${
          if configurationLimit == null
          then "null"
          else toString configurationLimit
        }) and
        services.comin.retention.deployment_boot_entry_capacity (${toString bootEntryCapacity}) differ.
        Two things prune the boot menu: systemd-boot's installer on every switch
        and comin on every deploy. The smaller value wins, so a mismatch makes
        the larger one a number that reads as a guarantee and is not. Set both to
        the same value (modules/nixos/boot.nix and modules/nixos/comin.nix).
      '')

    (assertTrue "boot-counting-off-${hostName}" (!cfg.boot.loader.systemd-boot.bootCounting.enable) ''
      bootCounting is enabled on this host. It cannot work alongside comin, which
      prunes the boot entries its bless step depends on; enabling it makes
      systemd-bless-boot fail and every switch exit 4. Manual rollback is picking an
      older generation from the systemd-boot menu. Fix the entry-set ownership
      conflict in modules/nixos/boot.nix before re-enabling it.
    '')

    # Even with counting off, nixpkgs still emits systemd-bless-boot.service,
    # which then fails against a comin-pruned entry and breaks switch with exit
    # 4. The module masks it; keep that from being removed accidentally.
    (assertTrue "bless-unit-disabled-${hostName}" (!cfg.systemd.services.systemd-bless-boot.enable) ''
      systemd-bless-boot.service is enabled. With boot counting off it has
      nothing to bless, and on a comin-pruned boot set it fails and makes
      switch-to-configuration exit 4. See modules/nixos/boot.nix.
    '')

    # The menu is only a rollback path if the user has time to select an older
    # entry before the default boots.
    (assertTrue "boot-loader-menu-visible-${hostName}" (
        cfg.boot.loader.timeout != null && cfg.boot.loader.timeout >= 3
      ) ''
        boot.loader.timeout is ${
          if cfg.boot.loader.timeout == null
          then "null"
          else toString cfg.boot.loader.timeout
        }; the systemd-boot menu is the manual rollback path and needs at least a
        3-second pause to select an older generation. Declared in
        modules/nixos/boot.nix.
      '')

    # successful/any are separate comin retention pools; if they are smaller
    # than the boot entry capacity or inverted relative to each other, comin
    # prunes history the rollback window assumes is still present.
    (assertTrue "comin-retention-consistent-${hostName}" (
        successfulCapacity >= bootEntryCapacity && anyCapacity >= successfulCapacity
      ) ''
        services.comin.retention capacities disagree: boot entries ${toString bootEntryCapacity},
        successful ${toString successfulCapacity}, any ${toString anyCapacity}.
        Keep successful >= boot entries and any >= successful so deployment
        history is not pruned below the rollback window.
      '')
  ];

  # ---------------------------------------------------------------------------
  # Portability: the fleet baseline must not assume a particular human exists or
  # a particular checkout path is present. These guard the decoupling that makes
  # adding a host (e.g. a kiosk) cheap.
  # ---------------------------------------------------------------------------
  portabilityInvariants = hostName: cfg: [
    # `my.containers.user` must be null or name a real account. Checking mere
    # existence is not enough: the podman module itself creates the entry via
    # `users.extraUsers`, so `hasAttr` is true even for a name that no one
    # actually declares. `isNormalUser` distinguishes a genuine account from that
    # artifact.
    (assertTrue "containers-user-is-real-account-${hostName}" (
        cfg.my.containers.user
        == null
        || (builtins.hasAttr cfg.my.containers.user cfg.users.users
          && cfg.users.users.${cfg.my.containers.user}.isNormalUser)
      ) ''
        my.containers.user is set to "${toString cfg.my.containers.user}" but no
        interactive account with that name is declared on this host. The podman module
        would create an empty group-membership stub rather than granting a real user
        container access. Declare the user, or set my.containers.user = null.
      '')

    # The baseline must not hardcode a username. A host with no interactive user
    # (e.g. a kiosk) still has to evaluate, so nothing in modules/ may reference
    # `users.users.munkien` directly. If such a reference is ever added, this
    # host-simulation in flake-parts/ would break; assert the option surface
    # instead: `my.containers.user` is the only user-naming knob in the baseline.
    (assertTrue "baseline-user-knob-is-nullable-${hostName}" (
        cfg.my.containers.user
        == null
        || builtins.isString cfg.my.containers.user
      ) ''
        my.containers.user must be null or a string.
      '')
  ];

  # ---------------------------------------------------------------------------
  # Server-only services must never appear on a graphical workstation.
  # ---------------------------------------------------------------------------
  serverOnlyContainers = ["frigate" "homeassistant" "authelia" "ialarm2mqtt" "matterjs-server" "omada"];

  serverInvariants = hostName: cfg: let
    # Containers now come from quadlet rather than arion. Read the same
    # declaration surface the services write to, so this check keeps meaning
    # what it did: which home-infra containers ended up on this host.
    containerNames = builtins.attrNames (cfg.virtualisation.quadlet.containers or {});
    leaked = builtins.filter (s: builtins.elem s serverOnlyContainers) containerNames;
    homeassistantContainer = cfg.virtualisation.quadlet.containers.homeassistant or null;
  in [
    (assertTrue "no-home-infra-on-desktop-${hostName}" (
        cfg.my.desktop.enable -> leaked == []
      ) ''
        Home-infra containers leaked onto a desktop host: ${lib.concatStringsSep ", " leaked}.
        These belong on the server (see server-home-1).
      '')

    (assertTrue "mqtt-service-implies-broker-${hostName}" (
        (cfg.services.zigbee2mqtt.enable or false) -> (cfg.services.mosquitto.enable or false)
      ) ''
        zigbee2mqtt is enabled without a local mosquitto broker. Either enable the
        broker or point zigbee2mqtt at a remote one.
      '')

    # The broker's port is written once, in the host's my.services.mosquitto.
    # The listener and every Nix-configured client must agree with it, so a
    # literal reintroduced in a service module is caught here. (ialarm2mqtt is
    # absent: its address is patched into the secret config at start, by a
    # script that reads the same helper.)
    (assertTrue "mqtt-port-from-catalogue-${hostName}" (let
      port = cfg.my.services.mosquitto.localPort or null;
      enabled = path: lib.attrByPath path false cfg;
    in
      ((cfg.services.mosquitto.enable or false)
        -> lib.all (l: l.port == port) cfg.services.mosquitto.listeners)
      && (enabled ["services" "zigbee2mqtt" "enable"]
        -> lib.hasSuffix ":${toString port}" cfg.services.zigbee2mqtt.settings.mqtt.server)
      && (enabled ["services" "ebusd" "enable"] -> cfg.services.ebusd.mqtt.port == port)
      && ((cfg.virtualisation.quadlet.containers or {}) ? frigate
        -> cfg.my.frigateSettings.mqtt.port == port)) ''
      The MQTT broker listener or one of its clients (zigbee2mqtt, ebusd,
      frigate) uses a port other than my.services.mosquitto's. Read the port
      through common/services/mqtt-broker.nix instead of writing a literal.
    '')

    (assertTrue "paseo-loopback-${hostName}" (
        !cfg.my.user.paseo.enable
        || (lib.hasPrefix "127.0.0.1:" cfg.my.user.paseo.listen
          && !(builtins.elem 6767 cfg.networking.firewall.allowedTCPPorts))
      ) ''
        Paseo has no password, so it must bind loopback only and must not be
        opened in the firewall. The current listen address is
        "${cfg.my.user.paseo.listen}". Use the Paseo relay or an SSH tunnel
        for remote access, or add authentication before exposing it.
      '')

    (assertTrue "zigbee2mqtt-frontend-loopback-${hostName}" (
        !(cfg.services.zigbee2mqtt.enable or false)
        || (cfg.services.zigbee2mqtt.settings.frontend.host or null) == "127.0.0.1"
      ) ''
        Zigbee2MQTT's frontend can control devices and save JS converters, and
        has no auth_token; it must bind loopback and be proxied behind Authelia.
      '')

    (assertTrue "homeassistant-not-privileged-${hostName}" (
        homeassistantContainer
        == null
        || (!(builtins.elem "--privileged" (homeassistantContainer.containerConfig.podmanArgs or []))
          && !(lib.any (v: lib.hasInfix "/run/dbus" v) (homeassistantContainer.containerConfig.volumes or [])))
      ) ''
        Home Assistant must not run --privileged or mount the host D-Bus
        socket; a compromised integration could otherwise escape to root.
      '')

    (assertTrue "caddy-admin-socket-${hostName}" (
        !(cfg.services.caddy.enable or false)
        || (lib.hasInfix "admin unix//run/caddy/admin.sock" cfg.services.caddy.globalConfig
          && (cfg.systemd.services.caddy.serviceConfig.RuntimeDirectory or null) == "caddy")
      ) ''
        Caddy's admin API must listen on the 0600 unix socket, not localhost:2019,
        so other local processes and host-network containers cannot rewrite the
        proxy or read the Cloudflare token.
      '')
  ];

  # ---------------------------------------------------------------------------
  # Backup coverage.
  #
  # `my.backup.paths` is declared even while the backup is disabled, so the
  # list can be reviewed and checked before the owner creates the secrets.
  # Preserved directories live under /persist; anything backed up must be one
  # of them (otherwise restic would silently back up a missing tmpfs path) or
  # the short-lived SQLite staging directory.
  # ---------------------------------------------------------------------------
  backupInvariants = hostName: cfg: let
    backupPaths = cfg.my.backup.paths;
    preserved =
      map (
        d:
          if builtins.isAttrs d
          then d.directory
          else d
      )
      cfg.preservation.preserveAt."/persist".directories;
    preservedBackupPaths = map (d: "/persist${d}") preserved;
    sqliteStaging = "/persist/var/backup/sqlite";
    unknownPaths =
      builtins.filter (p: !(builtins.elem p preservedBackupPaths) && p != sqliteStaging)
      backupPaths;
  in
    lib.optionals (cfg.my ? backup) [
      (assertTrue "backup-paths-are-preserved-or-staged-${hostName}" (unknownPaths == []) ''
        my.backup.paths contains path(s) that are neither a preserved directory
        under /persist nor the SQLite staging directory: ${lib.concatStringsSep ", " unknownPaths}.
        On a tmpfs root a path outside preservation disappears on reboot, so the
        backup would silently contain an empty or missing path.
      '')

      (assertTrue "backup-includes-sqlite-staging-${hostName}" (
          builtins.elem sqliteStaging backupPaths
        ) ''
          my.backup.paths does not include the SQLite staging directory
          ${sqliteStaging}. The live database files are excluded and replaced
          by snapshots written there; without it the databases are not backed
          up at all.
        '')
    ];

  # ---------------------------------------------------------------------------
  # Monitoring coverage.
  #
  # Gatus derives endpoints from my.services (ADR-0002 decision 4), plus a few
  # native services that are not declared there. These assertions guard the
  # derived result rather than restating it: every exposed service and vhost
  # must actually appear, with deliberate exceptions named explicitly.
  # ---------------------------------------------------------------------------
  monitoringInvariants = hostName: cfg:
    lib.optionals (cfg.my ? gatus && (cfg.services.gatus.enable or false)) (let
      endpoints = cfg.services.gatus.settings.endpoints or [];
      localUrls = map (e: e.url) (builtins.filter (e: (e.group or "") == "Local") endpoints);
      vhostUrls = map (e: e.url) (builtins.filter (e: (e.group or "") == "Via Caddy") endpoints);

      localPort = s:
        if s.proxyPort != null
        then s.proxyPort
        else if s.ports != []
        then builtins.head s.ports
        else null;

      # Documented exceptions to local TCP coverage:
      #   gatus -- the monitor cannot report on itself; if it is down nothing
      #            is running to send an alert. A self TCP check adds nothing.
      # matterjs-server is not in my.services: it runs on host networking with
      # ports not verified in this repo (docs/TODO.md), so there is nothing
      # verified to check. Add it together with declaring its exposure.
      monitoredExceptions = ["gatus"];

      expectedLocal = name: let
        s = cfg.my.services.${name};
        port = localPort s;
      in
        if port == null
        then null
        else "tcp://127.0.0.1:${toString port}";

      uncoveredServices =
        builtins.filter (
          name: let
            url = expectedLocal name;
          in
            !(builtins.elem name monitoredExceptions)
            && (url == null || !(builtins.elem url localUrls))
        )
        (builtins.attrNames cfg.my.services);

      expectedVhosts = builtins.filter (h: h != null) (lib.mapAttrsToList (_: s: s.hostname) cfg.my.services);
      uncoveredVhosts = builtins.filter (h: !(builtins.elem "https://${h}" vhostUrls)) expectedVhosts;

      tailnetUrls = map (e: e.url) (builtins.filter (e: (e.group or "") == "Via Tailscale") endpoints);
      expectedTailnet =
        map (s: "https://${toString cfg.my.tailnet.hostname}:${toString s.tailnetPort}")
        (builtins.filter (s: s.tailnetPort != null) (builtins.attrValues cfg.my.services));
      uncoveredTailnet = builtins.filter (u: !(builtins.elem u tailnetUrls)) expectedTailnet;

      requiredExtras =
        lib.optional (cfg.services.ebusd.enable or false) "tcp://127.0.0.1:${toString cfg.services.ebusd.port}";
      missingExtras = builtins.filter (u: !(builtins.elem u localUrls)) requiredExtras;
    in [
      (assertTrue "gatus-monitors-exposed-services-${hostName}" (uncoveredServices == []) ''
        my.services service(s) with no local Gatus endpoint:
        ${lib.concatStringsSep ", " uncoveredServices}.
        Every exposed service needs a TCP check (proxyPort or first port), or a
        documented entry in monitoredExceptions in flake-parts/tests.nix.
      '')

      (assertTrue "gatus-monitors-vhosts-${hostName}" (uncoveredVhosts == []) ''
        my.services hostname(s) with no Gatus HTTPS check:
        ${lib.concatStringsSep ", " uncoveredVhosts}.
        A local TCP check stays green when Caddy or its certificate is broken,
        which is why every vhost also needs the https:// endpoint.
      '')

      (assertTrue "gatus-monitors-tailnet-ports-${hostName}" (uncoveredTailnet == []) ''
        my.services tailnetPort(s) with no Gatus HTTPS check:
        ${lib.concatStringsSep ", " uncoveredTailnet}.
        The tailnet listener is the way in when the public zone is broken, so
        it must not be the one path nobody is watching.
      '')

      (assertTrue "gatus-monitors-native-extras-${hostName}" (missingExtras == []) ''
        Native service(s) enabled without a Gatus endpoint:
        ${lib.concatStringsSep ", " missingExtras}.
        These are not declared in my.services, so their endpoints must be added
        explicitly in common/services/gatus.nix.
      '')

      (assertTrue "gatus-ntfy-wiring-${hostName}" (
          if cfg.my.gatus.ntfy.enable
          then
            (cfg.services.gatus.environmentFile or null)
            != null
            && builtins.all (e: (e.alerts or []) != []) endpoints
          else !(builtins.hasAttr "gatus-env" cfg.age.secrets)
        ) ''
          Gatus ntfy alerting must attach an alert to every endpoint when
          enabled, and must not declare the gatus-env secret while disabled
          (the secret file does not exist yet; declaring it would break
          evaluation).
        '')
    ]);

  # ---------------------------------------------------------------------------
  # fail2ban: the Caddy jail must read Caddy's access log files.
  #
  # NixOS sets [DEFAULT] backend = systemd for journald-based jails. A file
  # jail that inherits it silently ignores logpath and never sees a line, which
  # is how the Caddy jail would be inert without an explicit file backend.
  # ---------------------------------------------------------------------------
  fail2banInvariants = hostName: cfg:
    lib.optionals (cfg.services.fail2ban.enable or false) (let
      jails = cfg.services.fail2ban.jails;
      caddyJail = jails.caddy or null;
      caddySettings =
        if caddyJail != null && builtins.isAttrs caddyJail
        then caddyJail.settings
        else {};
      caddyBackend = caddySettings.backend or "inherit-systemd";
      expectedLogpath = "${cfg.services.caddy.logDir or "/var/log/caddy"}/*.log";
    in [
      (assertTrue "fail2ban-caddy-jail-enabled-${hostName}" (
          caddyJail != null && builtins.isAttrs caddyJail && (caddyJail.enabled or false)
        ) ''
          The Caddy fail2ban jail is missing or disabled.
        '')

      (assertTrue "fail2ban-caddy-reads-log-files-${hostName}" (
          caddyJail
          != null
          && caddyBackend != "inherit-systemd"
          && caddyBackend != "systemd"
          && (caddySettings.logpath or null) == expectedLogpath
        ) ''
          The Caddy fail2ban jail must use a file backend (e.g. "auto" or
          "polling") and logpath ${expectedLogpath}. Found backend
          "${caddyBackend}" and logpath ${
            if (caddySettings.logpath or null) == null
            then "null"
            else caddySettings.logpath
          }. [DEFAULT] inherits backend = systemd from NixOS, which ignores
          logpath and leaves the jail watching no Caddy requests.
        '')

      (assertTrue "fail2ban-sshd-jail-enabled-${hostName}" (
          jails.sshd.enabled or false
        ) ''
          The sshd fail2ban jail is missing or disabled.
        '')
    ]);

  # ---------------------------------------------------------------------------
  # quadlet wiring.
  #
  # Every failure these guard against actually happened on server-home-1 in one
  # session, and every one of them was invisible to `nix flake check` and
  # `nh os build` because they are runtime properties of the generated units:
  #
  #   - units generated nowhere (tmpfs root, generator ran before /etc existed)
  #   - authelia crash-looping on a short image name with auto-update enabled
  #   - container images silently drifting while the tag moved upstream
  #
  # Assert them at evaluation time instead of discovering them by reboot.
  #
  # Image policy (L11): every image is pinned to an explicit version tag and a
  # sha256 digest; auto-update is off so a moved upstream tag cannot start
  # running unreviewed code. Shared settings come from
  # common/services/quadlet-defaults.nix.
  # ---------------------------------------------------------------------------
  quadletInvariants = hostName: cfg: let
    containers = cfg.virtualisation.quadlet.containers or {};
    containerNames = builtins.attrNames containers;

    # A docker-archive built by Nix is content-addressed in /nix/store, so its
    # exact bytes are already pinned by the store hash (used for the temporary
    # patched Authelia image).
    isLocalArchive = image: lib.hasPrefix "docker-archive:" image;

    # Podman resolves a short name via search registries, which makes the
    # actual publisher ambiguous. Require registry/repository:tag@sha256:…
    fullyQualified = image:
      isLocalArchive image
      || builtins.match "[^/]+\\.[^/]+/.*" image != null;

    # Pin both the tag (for humans and predictable upgrade intent) and the
    # manifest-list digest (for exact bytes).
    pinnedWithDigest = image:
      isLocalArchive image
      || builtins.match ".*:[^:@/]+@sha256:[0-9a-f]{64}" image != null;

    unqualifiedImages =
      builtins.filter (
        name: !fullyQualified containers.${name}.containerConfig.image
      )
      containerNames;

    unpinnedImages =
      builtins.filter (
        name: !pinnedWithDigest containers.${name}.containerConfig.image
      )
      containerNames;

    autoUpdated =
      builtins.filter (
        name: (containers.${name}.containerConfig.autoUpdate or null) != null
      )
      containerNames;

    # Every container must go through mkContainer so restart policy, boot
    # ordering, logging and hardening cannot silently disappear from one unit.
    missingSharedDefaults =
      builtins.filter (
        name: let
          c = containers.${name};
          after = c.unitConfig.After or [];
          wants = c.unitConfig.Wants or [];
          container = c.containerConfig;
        in
          !(builtins.elem "network-online.target" after)
          || !(builtins.elem "network-online.target" wants)
          || (container.logDriver or null) != "journald"
          || (container.noNewPrivileges or null) != true
          || (c.serviceConfig.Restart or null) != "always"
      )
      containerNames;
  in
    lib.optionals (containers != {}) [
      # The units must exist somewhere the generator will actually look. On a
      # tmpfs root the default /etc/containers/systemd is empty when generators
      # run, so QUADLET_UNIT_DIRS must point at a store path.
      (assertTrue "quadlet-generator-units-reachable-${hostName}" (
          (cfg.systemd.generatorEnvironment.QUADLET_UNIT_DIRS or "") != ""
        ) ''
          virtualisation.quadlet declares containers but
          systemd.generatorEnvironment.QUADLET_UNIT_DIRS is unset.

          systemd runs generators before /etc is populated on a tmpfs root, so
          podman's generator finds an empty /etc/containers/systemd and emits no
          units. Every container unit then reports as `bad` and nothing starts.
          See common/services/quadlet-boot-order.nix.
        '')

      (assertTrue "quadlet-images-fully-qualified-${hostName}" (
          unqualifiedImages == []
        ) ''
          Container image(s) use a short name without a registry host:
          ${lib.concatStringsSep ", " unqualifiedImages}

          Prefix the image with its registry host (docker.io/, ghcr.io/, ...)
          so podman does not resolve it ambiguously through its search list.
        '')

      (assertTrue "quadlet-images-pinned-with-digest-${hostName}" (
          unpinnedImages == []
        ) ''
          Container image(s) are not pinned to an explicit tag + sha256 digest:
          ${lib.concatStringsSep ", " unpinnedImages}

          Use repo:tag@sha256:<manifest-list-digest> so an upstream tag move
          cannot change what runs as root on the next start. Get the digest with
            skopeo inspect docker://<repo>:<tag> | jq -r .Digest
          Floating tags (:stable / :latest) and auto-update are not allowed;
          bump the pin deliberately in Nix.
        '')

      (assertTrue "quadlet-auto-update-disabled-${hostName}" (
          autoUpdated == []
        ) ''
          Container(s) opt in to podman auto-update:
          ${lib.concatStringsSep ", " autoUpdated}

          Images are pinned by tag and digest; auto-update would pull past the
          pin. Remove autoUpdate from the container and bump the image in Nix.
        '')

      (assertTrue "quadlet-shared-defaults-applied-${hostName}" (
          missingSharedDefaults == []
        ) ''
          Container(s) are missing shared quadlet defaults (network-online
          ordering, LogDriver=journald, NoNewPrivileges=true, Restart=always):
          ${lib.concatStringsSep ", " missingSharedDefaults}

          Declare them through common/services/quadlet-defaults.nix
          `mkContainer` instead of hand-writing the container block.
        '')
    ];

  # ---------------------------------------------------------------------------
  # Guards for removed/renamed options, so dead config cannot silently return.
  # ---------------------------------------------------------------------------
  removedOptionsInvariants = hostName: cfg: [
    (assertTrue "no-my-server-option-${hostName}" (!(cfg.my ? server)) ''
      `my.server.enable` was removed as unused. If it is being reintroduced,
      remove this assertion and wire it to something that actually reads it.
    '')

    (assertTrue "no-my-graphical-option-${hostName}" (!(cfg.my ? graphical)) ''
      `my.graphical.enable` never existed; the flag is `my.desktop.enable`.
    '')
  ];

  # Which invariant groups apply to a host is decided by `my.role`, declared in
  # the host file, not inferred from `my.desktop.enable`. Inferring would mean a
  # host whose desktop module failed to import silently got a weaker set, and
  # the suite would pass because the thing it was checking had disappeared.
  #
  # The fleet-wide groups apply to every host, kiosk included: tmpfs root,
  # /persist, SSH hardening, comin, tailscale and immutable users are true of any
  # machine in this fleet.
  #
  # `desktopInvariants` is scoped to role "desktop". Two of its original four
  # assertions were already gated on `my.desktop.enable` internally and would
  # hold on any host; one of those (`headless-has-no-display-manager`) guards the
  # *non*-desktop case, so it moved to `graphicalExclusionInvariants` above
  # rather than being scoped away. The coverage check below proves no assertion
  # was orphaned by this scoping.
  #
  # `serverInvariants` deliberately stays fleet-wide. Its two assertions are
  # already conditional — one fires only when `my.desktop.enable` is set, the
  # other only when zigbee2mqtt is enabled — so they are meaningful on *any*
  # host and scoping them to role "server" would silently stop guarding against
  # home-infra leaking onto a desktop. Scoping by role is for assertions that
  # are meaningless off-role, not for assertions that merely look serverish.
  invariantsFor = hostName: cfg:
    fleetInvariants hostName cfg
    ++ portabilityInvariants hostName cfg
    ++ rollbackInvariants hostName cfg
    ++ storageInvariants hostName cfg
    ++ removedOptionsInvariants hostName cfg
    ++ quadletInvariants hostName cfg
    ++ serverInvariants hostName cfg
    ++ backupInvariants hostName cfg
    ++ monitoringInvariants hostName cfg
    ++ fail2banInvariants hostName cfg
    ++ graphicalExclusionInvariants hostName cfg
    ++ roleInvariants hostName cfg
    ++ lib.optionals (cfg.my.role == "desktop") (desktopInvariants hostName cfg);

  perHostChecks = pkgs:
    lib.mapAttrs' (
      hostName: host:
        lib.nameValuePair "fleet-assertions-${hostName}" (mkAssertionCheck pkgs hostName (invariantsFor hostName host.config))
    )
    hosts;

  # ---------------------------------------------------------------------------
  # Repository-level checks, not tied to any single host's config.
  # ---------------------------------------------------------------------------
  # The user-scoped option checks inspect every Home Manager user on every
  # host, derived rather than naming `pc-anders`/`munkien` so renaming either
  # does not break the suite.
  #
  # `my.user` reaches Home Manager through `home-manager.sharedModules` in
  # modules/nixos/home-manager.nix, so every Home Manager user on every host is
  # expected to have it. The users are deliberately NOT filtered down to those
  # that have `my`: that filter is what used to make the check vacuous. If the
  # declaring module stopped being imported, the filter matched nobody, the
  # assertion list was empty, and the check passed on the regression it exists
  # to catch.
  hmUsers = lib.concatLists (lib.mapAttrsToList (
      hostName: host:
        lib.mapAttrsToList (userName: user: {
          inherit hostName userName user;
          id = "${userName}@${hostName}";
        })
        host.config.home-manager.users
    )
    hosts);

  hmUserHasOptions = u: (u.user ? my) && (u.user.my ? user);

  desktopHostsWithoutHmUser = builtins.attrNames (lib.filterAttrs (
      _: host: host.config.my.role == "desktop" && host.config.home-manager.users == {}
    )
    hosts);

  repoChecks = pkgs: {
    # `invariantsFor` selects groups by role, so a group can be wired to nothing
    # and still look fine — the suite would simply never run it. This proves
    # every group contributes at least one assertion somewhere. Without it,
    # mis-scoping an invariant is invisible: it just stops checking.
    "fleet-assertions-invariant-coverage" = let
      # Every group that `invariantsFor` *could* select. The check is that each
      # one is actually reached for at least one host — i.e. appears in the
      # selected set — not that the function returns a non-empty list when
      # called directly. A group wired into nothing still returns assertions if
      # you call it, which is exactly the failure mode being guarded against.
      allGroups = {
        fleet = fleetInvariants;
        portability = portabilityInvariants;
        rollback = rollbackInvariants;
        storage = storageInvariants;
        removedOptions = removedOptionsInvariants;
        quadlet = quadletInvariants;
        server = serverInvariants;
        backup = backupInvariants;
        monitoring = monitoringInvariants;
        fail2ban = fail2banInvariants;
        graphicalExclusion = graphicalExclusionInvariants;
        role = roleInvariants;
        desktop = desktopInvariants;
      };

      # Names contributed by one group on one host.
      namesOf = group: host: map (a: a.name) (group host.config.networking.hostName host.config);

      # Names actually selected for that host by the role-based selector.
      selected = lib.concatMap (host: map (a: a.name) (invariantsFor host.config.networking.hostName host.config)) (lib.attrValues hosts);

      # A group is reachable if any assertion name it would produce for any host
      # is present in the selected set.
      reachable =
        lib.mapAttrs (
          _: group: lib.any (host: lib.any (n: builtins.elem n selected) (namesOf group host)) (lib.attrValues hosts)
        )
        allGroups;

      orphans = builtins.attrNames (lib.filterAttrs (_: ok: !ok) reachable);
    in
      mkAssertionCheck pkgs "invariant-coverage" [
        (assertTrue "every-invariant-group-is-selected-somewhere" (orphans == []) ''
          Invariant group(s) produce assertions that `invariantsFor` never
          selects for any host: ${lib.concatStringsSep ", " orphans}.
          Such a group is dead: the suite passes because nothing checked it.
          Either wire it into `invariantsFor` or delete it.
        '')
      ];

    # A shared baseline module must not assume a specific human exists. Evaluate
    # proton-vpn on a synthetic host with no munkien account and an explicitly
    # configured download owner, and check both the source and the rendered
    # tmpfiles rule. This is the no-user-host regression guard for issue #55.
    "fleet-assertions-no-user-proton-vpn" = let
      syntheticHost = lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ({lib, ...}: {
            options.age.secrets = lib.mkOption {
              type = lib.types.attrsOf (lib.types.submodule {
                options = {
                  rekeyFile = lib.mkOption {type = lib.types.path;};
                  mode = lib.mkOption {
                    type = lib.types.str;
                    default = "0400";
                  };
                  owner = lib.mkOption {
                    type = lib.types.str;
                    default = "root";
                  };
                  path = lib.mkOption {
                    type = lib.types.str;
                    default = "/run/secrets/proton-wg";
                  };
                };
              });
              default = {};
            };
          })
          # The module preserves qBittorrent's state directory, so the synthetic
          # host needs the option declarations it writes to.
          inputs.preservation.nixosModules.preservation
          ../modules/nixos/proton-vpn.nix
          (_: {
            my.protonVpn = {
              enable = true;
              endpoint = "127.0.0.1:51820";
              peerPublicKey = "test-peer-key";
              downloadDir = "/var/lib/torrents";
              downloadOwner = "torrentowner";
            };
            users.users.torrentowner = {
              isNormalUser = true;
            };
            networking.firewall.enable = true;
          })
        ];
      };

      moduleText = builtins.readFile ../modules/nixos/proton-vpn.nix;
      tmpfiles = syntheticHost.config.systemd.tmpfiles.rules;
      downloadRule =
        lib.findFirst (r: lib.hasPrefix "d /var/lib/torrents " r) "" tmpfiles;
    in
      mkAssertionCheck pkgs "no-user-proton-vpn" [
        (assertTrue "proton-vpn-module-has-no-hardcoded-username" (!(lib.hasInfix "munkien" moduleText)) ''
          modules/nixos/proton-vpn.nix mentions "munkien". Shared baseline
          modules must read user-specific values from options instead of
          assuming a particular account exists.
        '')

        (assertTrue "proton-vpn-download-rule-uses-configured-owner" (
            lib.hasInfix "torrentowner qbittorrent" downloadRule
          ) ''
            Expected the synthetic no-user host's tmpfiles rule for
            /var/lib/torrents to use the configured downloadOwner "torrentowner",
            got: ${downloadRule}
          '')
      ];

    # User-scoped options live in the Home Manager config, not the NixOS one.
    #
    # The first two assertions are what keep the rest from passing vacuously: a
    # desktop host must have a Home Manager user at all, and every Home Manager
    # user must actually carry the `my.user` option set. Only a fleet with no
    # desktop host and no Home Manager user anywhere yields an empty-handed
    # pass, and that fleet has no user options to check.
    "fleet-assertions-user-options" = mkAssertionCheck pkgs "user-options" (
      [
        (assertTrue "desktop-hosts-have-home-manager-user" (desktopHostsWithoutHmUser == []) ''
          Host(s) with my.role = "desktop" declare no Home Manager user:
          ${lib.concatStringsSep ", " desktopHostsWithoutHmUser}.
          A desktop is configured through Home Manager; without a user the
          user-scoped option checks below would have nothing to inspect.
        '')
      ]
      ++ lib.concatMap (u: [
        (assertTrue "home-manager-user-has-my-user-options-${u.id}" (hmUserHasOptions u) ''
          Home Manager user ${u.id} has no `my.user` options. They are declared in
          modules/nixos/profile.nix and reach Home Manager through
          `home-manager.sharedModules` in modules/nixos/home-manager.nix; that
          import has been dropped or the options were moved. Everything under
          modules/home that reads `config.my.user` depends on it.
        '')
      ])
      hmUsers
      ++ lib.concatMap (u: [
        (assertTrue "no-user-media-option-${u.id}" (!(u.user.my.user ? media)) ''
          `my.user.media.enable` was removed as unused (media.nix gates on
          my.desktop.enable). If reintroducing, wire it to a consumer.
        '')
        (assertTrue "user-developer-option-exists-${u.id}" (u.user.my.user ? developer) ''
          `my.user.developer.enable` is consumed by modules/home/developer.nix and
          must remain declared.
        '')
        (assertTrue "user-autostart-option-exists-${u.id}" (u.user.my.user ? autostart) ''
          `my.user.autostart` is consumed by modules/home/autostart.nix and must
          remain declared.
        '')
      ]) (builtins.filter hmUserHasOptions hmUsers)
    );
  };
in {
  perSystem = {
    pkgs,
    system,
    ...
  }: {
    checks = lib.optionalAttrs (system == "x86_64-linux") (perHostChecks pkgs // repoChecks pkgs);
  };
}
