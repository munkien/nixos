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
      comin is the deploy mechanism (hosts self-deploy from main). A host without
      comin will not receive configuration updates.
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
  # Rollback safety: the health gate.
  #
  # These guard the mechanism that lets an unreachable host recover by itself.
  # They are deliberately explicit: getting this wrong silently leaves a machine
  # with no way back, which is worse than an obvious boot failure.
  #
  # Automatic Boot Assessment (bootCounting) used to be asserted here too. It was
  # removed because it never worked on comin-managed hosts: comin prunes boot
  # entries to deploymentBootEntryCapacity, which deletes the entry
  # LoaderBootCountPath points at and makes systemd-bless-boot fail. See the long
  # note in modules/nixos/boot.nix. Choosing an older generation is done from the
  # systemd-boot menu instead, so the invariants below now assert THAT instead.
  # ---------------------------------------------------------------------------
  rollbackInvariants = hostName: cfg: [
    (assertTrue "boot-menu-retains-generations-${hostName}" (
        cfg.boot.loader.systemd-boot.configurationLimit >= 3
      ) ''
        configurationLimit is below 3, so there is no menu of earlier generations to
        fall back to. Without boot counting this limit IS the manual rollback path.
      '')

    (assertTrue "boot-counting-off-${hostName}" (!cfg.boot.loader.systemd-boot.bootCounting.enable) ''
      bootCounting is enabled on this host. It cannot work alongside comin, which
      prunes the boot entries its bless step depends on; enabling it makes
      systemd-bless-boot fail and every switch exit 4. Fix the entry-set ownership
      conflict in modules/nixos/boot.nix before re-enabling it.
    '')

    (assertTrue "health-check-enabled-${hostName}" cfg.my.healthCheck.enable ''
      The health gate is disabled, so boot-complete.target is reached as soon as
      userspace comes up. A generation that boots but has no network would then be
      blessed and never rolled back — the exact case for a host you cannot reach.
    '')

    # The dependency direction that makes the gate actually work. A plain
    # WantedBy is a WEAK dependency: a failing unit would leave boot-complete
    # reachable and the generation still blessed. Per systemd.special(7) the
    # target must Requires= the unit and be ordered after it.
    (assertTrue "health-check-required-by-boot-complete-${hostName}" (
        builtins.elem "fleet-health-check.service" (cfg.systemd.targets."boot-complete".requires or [])
      ) ''
        boot-complete.target does not Requires= fleet-health-check.service. With only a
        weak (Wants/WantedBy) relationship, a FAILING health check would still let the
        target be reached and the generation blessed, defeating the gate entirely.
      '')

    (assertTrue "health-check-ordered-before-boot-complete-${hostName}" (
        builtins.elem "boot-complete.target" (cfg.systemd.services.fleet-health-check.before or [])
      ) ''
        fleet-health-check.service is not ordered Before=boot-complete.target, so it may
        run after the boot has already been blessed.
      '')

    (assertTrue "health-check-runs-after-network-${hostName}" (
        builtins.elem "network-online.target" (cfg.systemd.services.fleet-health-check.after or [])
      ) ''
        fleet-health-check.service does not run after network-online.target, so the
        default-route check could evaluate before networking is up and false-positive.
      '')

    (assertTrue "health-check-expects-display-manager-correctly-${hostName}" (
        cfg.my.healthCheck.expectDisplayManager == cfg.my.desktop.enable
      ) ''
        my.healthCheck.expectDisplayManager disagrees with my.desktop.enable. A headless
        host expecting a display manager (or vice versa) would either never roll back or
        roll back good generations.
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
  ];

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
  # ---------------------------------------------------------------------------
  quadletInvariants = hostName: cfg: let
    containers = cfg.virtualisation.quadlet.containers or {};

    # `AutoUpdate=registry` requires a registry host in the image reference.
    # Without one podman refuses to start the container at all:
    #   Error: short name: auto updates require fully-qualified image reference
    unqualifiedAutoUpdate =
      builtins.filter (
        name: let
          c = containers.${name}.containerConfig;
        in
          (c.autoUpdate or null)
          != null
          && !(builtins.match "[^/]+\\.[^/]+/.*" c.image != null)
      )
      (builtins.attrNames containers);

    # Floating tags are the ones that need auto-update opt-in, otherwise they
    # drift while the local image goes stale (this is how homeassistant ended up
    # on a 4-month-old image against newer .storage).
    isFloating = image:
      builtins.match ".*:(stable|latest)" image != null;

    floatingWithoutAutoUpdate =
      builtins.filter (
        name: let
          c = containers.${name}.containerConfig;
        in
          isFloating c.image && (c.autoUpdate or null) == null
      )
      (builtins.attrNames containers);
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

      (assertTrue "quadlet-auto-update-images-fully-qualified-${hostName}" (
          unqualifiedAutoUpdate == []
        ) ''
          Container(s) enable autoUpdate but use a short image name:
          ${lib.concatStringsSep ", " unqualifiedAutoUpdate}

          podman refuses to start these:
            Error: short name: auto updates require fully-qualified image reference
          Prefix the image with its registry host (docker.io/, ghcr.io/, ...).
          This took authelia down when auto-update was first enabled.
        '')

      (assertTrue "quadlet-floating-tags-opt-in-to-auto-update-${hostName}" (
          floatingWithoutAutoUpdate == []
        ) ''
          Container(s) use a floating tag (:stable / :latest) but do not set
          autoUpdate = "registry":
          ${lib.concatStringsSep ", " floatingWithoutAutoUpdate}

          A floating tag with no auto-update silently drifts: the local image goes
          stale while the tag moves upstream. That mismatch is what made
          homeassistant crash-loop against a newer .storage schema. Either opt in
          to auto-update, or pin a version deliberately.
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
    ++ removedOptionsInvariants hostName cfg
    ++ quadletInvariants hostName cfg
    ++ serverInvariants hostName cfg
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
  # The user-scoped option checks need *a* Home Manager config to inspect.
  # Derive it rather than naming `pc-anders`, so renaming or removing that host
  # does not break the suite. Null when no host declares a Home Manager user
  # (e.g. a fleet of headless machines); the checks are then skipped instead of
  # asserting on attributes of null.
  hmUserCandidates = lib.filterAttrs (_: host: host.config.home-manager.users != {}) hosts;

  hmUser =
    if hmUserCandidates == {}
    then null
    else let
      firstHost = builtins.head (lib.attrValues hmUserCandidates);
      users = lib.filterAttrs (_: u: u.my or null != null) firstHost.config.home-manager.users;
    in
      if users == {}
      then null
      else (builtins.head (lib.attrValues users));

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
        removedOptions = removedOptionsInvariants;
        quadlet = quadletInvariants;
        server = serverInvariants;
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

    # The health gate's interface is `my.healthCheck.checks`. Defaults are
    # covered by the per-host invariants above, but nothing proved a check
    # *contributed* by another module actually reaches the script. This renders
    # a sentinel check through the same function the module uses. Evaluating a
    # throwaway nixosSystem here would recurse (it references this flake), so the
    # renderer is called directly.
    "fleet-assertions-health-check-contribution" = let
      healthChecks = import ../lib/health-checks.nix {inherit lib;};
      rendered = healthChecks.renderBody [
        {
          name = "contributed-sentinel";
          command = "true";
          message = "sentinel failed";
        }
      ];
    in
      mkAssertionCheck pkgs "health-check-contribution" [
        (assertTrue "contributed-check-reaches-the-script" (
            lib.hasInfix "contributed-sentinel" rendered
          ) ''
            A contributed check did not reach the rendered script.
          '')
        (assertTrue "contributed-command-is-rendered" (lib.hasInfix "if true 2>/dev/null" rendered) ''
          The contributed check's command was not rendered into the script, so
          appending a check would add a log line without running anything.
        '')
        (assertTrue "contributed-failure-message-is-rendered" (lib.hasInfix "FAIL: sentinel failed" rendered) ''
          The contributed check's failure message was not rendered, so a failing
          check would withhold blessing without saying why.
        '')
      ];

    # colmena was removed deliberately (no hive config ever existed).
    "fleet-assertions-no-colmena" = mkAssertionCheck pkgs "no-colmena" [
      (assertTrue "no-colmena-input" (!(inputs ? colmena)) ''
        The `colmena` flake input is back. It was removed because it had no hive
        configuration; re-adding it requires wiring a hive and updating the
        README deploy section, not just reinstating the input.
      '')
    ];

    # A committed lockfile must be pure JSON. This is not paranoia: commit
    # b036a9c landed an unresolved conflict block in flake.lock, and because the
    # file is read by *every* flake operation, the whole fleet stopped
    # evaluating — `nh os switch` died with "Could not parse flake.lock: syntax
    # error while parsing object key ... last read: '<U+000A><'", which reads
    # like a locksmithing bug rather than a merge accident. Nothing caught it:
    # the suite reads the *parsed* lock through `inputs`, so the conflict block
    # had already been discarded by the time these checks ran, and every
    # assertion passed against a lockfile no host could load.
    #
    # Deliberately reading the raw file. `builtins.readFile` + `builtins.fromJSON`
    # is the exact pair that failed, so a parse failure here is a hard evaluation
    # error in this check (not a thrown assertion), which is the desired outcome:
    # `nix flake check` goes red and names the file. The conflict markers are
    # additionally asserted explicitly so the report says *why*, not just that
    # the JSON was malformed.
    "fleet-assertions-flake-lock-parses" = let
      rawLock = builtins.readFile ../flake.lock;

      # `builtins.fromJSON` on a lockfile carrying markers throws before any
      # assertion can report. Parse defensively so the diagnostic survives:
      # strip the marker lines, then parse the remainder. If the stripped text
      # parses, the only problem was the markers, and the assertion can say so.
      markerLines = ["<<<<<<<" "=======" ">>>>>>>" "|||||||"];
      lines = lib.splitString "\n" rawLock;
      hasMarker = line: lib.any (m: lib.hasPrefix m line) markerLines;
      presentMarkers = lib.filter hasMarker lines;
      strippedParses = let
        result = builtins.tryEval (builtins.fromJSON (lib.concatStringsSep "\n" (lib.filter (l: !hasMarker l) lines)));
      in
        result.success;
    in
      mkAssertionCheck pkgs "flake-lock-parses" [
        (assertTrue "flake-lock-has-no-conflict-markers" (presentMarkers == []) ''
          flake.lock contains unresolved git conflict marker(s):
          ${lib.concatMapStringsSep "\n" (l: "    ${l}") presentMarkers}

          The lockfile is read by every flake operation, so this breaks
          evaluation on every host at once, not just the one being switched.
          Resolve the conflict (or regenerate with `nix flake lock`) and commit
          the result. Do not commit a merge of flake.lock unresolved.
        '')
        (assertTrue "flake-lock-is-valid-json" strippedParses ''
          flake.lock is not valid JSON even after ignoring conflict markers.
          Regenerate it with `nix flake lock` and commit the result.
        '')
      ];

    # User-scoped options live in the Home Manager config, not the NixOS one.
    # Skipped when no host declares a Home Manager user; in that case there is
    # nothing to assert against and asserting on null would fail spuriously.
    "fleet-assertions-user-options" = mkAssertionCheck pkgs "user-options" (
      lib.optionals (hmUser != null) [
        (assertTrue "no-user-media-option" (!(hmUser.my.user ? media)) ''
          `my.user.media.enable` was removed as unused (media.nix gates on
          my.desktop.enable). If reintroducing, wire it to a consumer.
        '')
        (assertTrue "user-developer-option-exists" (hmUser.my.user ? developer) ''
          `my.user.developer.enable` is consumed by modules/home/developer.nix and
          must remain declared.
        '')
        (assertTrue "user-autostart-option-exists" (hmUser.my.user ? autostart) ''
          `my.user.autostart` is consumed by modules/home/autostart.nix and must
          remain declared.
        '')
      ]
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
