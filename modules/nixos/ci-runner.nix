# Disposable GitHub Actions runners: one Ubuntu VM per job.
#
# A job is code someone else wrote (a pull request, an npm package), so nothing
# it touches may outlive it or reach this machine:
#
#   - Every job boots a fresh overlay on a read-only Ubuntu image and gets a
#     just-in-time runner that takes one job. The VM powers off, the overlay is
#     recreated, and the next runner registers.
#   - The GitHub token never enters the VM, nor the unit that runs QEMU. Only
#     ci-runner-mint@ reads it, and hands over a registration for one job.
#   - The VM reaches the internet, but not localhost, the LAN, Docker networks
#     or the tailnet. QEMU's user-mode network sends all guest traffic from
#     QEMU's own process, so systemd's per-unit IP filter applies to it. No
#     bridge, no firewall rules, nothing for Docker or libvirt to collide with.
#
# No VM starts at boot: `sudo ci-runner on`, and `off` lets jobs finish. Only a
# timer is always there, and it does nothing while the runners are off.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.my.ciRunner;
  user = "ci-runner";
  # The mint unit holds the organisation token; give it its own UID so a QEMU
  # guest escape as `ci-runner` cannot read its credentials.
  mintUser = "ci-runner-mint";
  mintGroup = "ci-runner-mint";
  runDir = "/run/ci-runner";
  baseImage = "${cfg.stateDir}/image/base.qcow2";

  ubuntuCloudKeyring =
    pkgs.runCommand "ubuntu-cloud-image-keyring.gpg" {
      nativeBuildInputs = [pkgs.gnupg];
    } ''
      export GNUPGHOME=$(mktemp -d)
      gpg --batch --dearmor -o "$out" ${../../keys/ubuntu-cloud-image-signing-key.asc}
    '';
  slots = map toString (lib.range 1 cfg.count);
  mac = "52:54:00:12:34:56"; # The same in every VM: they never share a network.

  # A VM that lived this long counts as healthy, and the next one starts at
  # once. A shorter life counts as a failure and slows the restarts down.
  healthySec = 60;

  # Shared by `ci-runner on` and the timer.
  imageIsStale = ''[ -n "$(find ${baseImage} -mtime +6)" ]'';

  # ---------------------------------------------------------------- the guest

  # Root in the guest reads the one-job registration and drops to `runner`.
  # Through the environment, not argv.
  guestRun = ''
    #!/bin/bash
    set -euo pipefail
    ACTIONS_RUNNER_INPUT_JITCONFIG="$(cat /sys/firmware/qemu_fw_cfg/by_name/opt/ci/jitconfig/raw)"
    export ACTIONS_RUNNER_INPUT_JITCONFIG HOME=/home/runner USER=runner LOGNAME=runner
    cd /home/runner/actions-runner
    exec setpriv --reuid=runner --regid=runner --init-groups ./run.sh
  '';

  # A power button press (`ci-runner off`) waits for the running job.
  guestDrain = ''
    #!/bin/bash
    while pgrep -f Runner.Worker >/dev/null; do sleep 2; done
  '';

  guestUnit = ''
    [Unit]
    Description=One GitHub Actions job, then power off
    Wants=network-online.target
    After=network-online.target docker.service
    ConditionPathExists=/sys/firmware/qemu_fw_cfg/by_name/opt/ci/jitconfig/raw

    [Service]
    ExecStart=/opt/ci/run
    ExecStop=/opt/ci/drain
    ExecStopPost=systemctl poweroff --no-block
    TimeoutStopSec=1h

    [Install]
    WantedBy=multi-user.target
  '';

  # The workspace must be ~/work/<repo>/<repo> (work_folder below) and .NET must
  # have a directory the job may write: there is no sudo in a job.
  guestProvision = ''
    #!/bin/bash
    set -euxo pipefail
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -q
    apt-get -y -q upgrade
    apt-get -y -q install build-essential ca-certificates curl docker.io gh git \
      git-lfs gnupg jq python3 python3-venv rsync unzip xz-utils zip

    # Chrome from Google's signed apt repository, with a pinned key.
    install -d -m 0755 /etc/apt/keyrings
    gpg --batch --yes --dearmor -o /etc/apt/keyrings/google-chrome.gpg \
      /opt/ci/google-linux-signing-key.asc
    echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/google-chrome.gpg] https://dl.google.com/linux/chrome/deb/ stable main" \
      > /etc/apt/sources.list.d/google-chrome.list
    apt-get update -q
    # Also brings the system libraries Playwright's Chromium needs.
    apt-get -y -q install google-chrome-stable

    # The docker group is root in the guest. The VM is the boundary, not the user.
    useradd -m -s /bin/bash -G docker runner
    install -d -o runner -g runner /home/runner/actions-runner
    cd /home/runner/actions-runner
    curl -fsSL -o /tmp/runner.tar.gz \
      https://github.com/actions/runner/releases/download/v${cfg.runnerVersion}/actions-runner-linux-x64-${cfg.runnerVersion}.tar.gz
    echo "${cfg.runnerSha256}  /tmp/runner.tar.gz" | sha256sum -c -
    chmod 644 /tmp/runner.tar.gz
    runuser -u runner -- tar -xzf /tmp/runner.tar.gz
    rm /tmp/runner.tar.gz
    ./bin/installdependencies.sh
    cat > .env <<'ENV'
    LANG=C.UTF-8
    ImageOS=ubuntu24
    PATH=/home/runner/.dotnet:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
    RUNNER_TOOL_CACHE=/home/runner/toolcache
    AGENT_TOOLSDIRECTORY=/home/runner/toolcache
    DOTNET_INSTALL_DIR=/home/runner/.dotnet
    DOTNET_ROOT=/home/runner/.dotnet
    DOTNET_CLI_TELEMETRY_OPTOUT=1
    DOTNET_NOLOGO=1
    ENV
    chown runner:runner .env

    for image in ${lib.escapeShellArgs cfg.dockerImages}; do docker pull -q "$image"; done

    # Each boot lives for one job; the image itself is rebuilt instead.
    systemctl disable apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service
    echo qemu_fw_cfg > /etc/modules-load.d/ci.conf
    systemctl enable ci-job.service
    touch /etc/cloud/cloud-init.disabled
    sync
  '';

  # The serial getty hangs up ttyS0 mid-provision, which turns writes on an
  # inherited fd into EIO. So the log goes to a file and is replayed on a fresh
  # open, and the marker the host waits for depends on how provisioning ended,
  # not on one write to the console: it is retried, and never sent after a
  # failure. Off either way: without the marker the host discards the image.
  guestImage = ''
    #!/bin/bash
    ok=0
    /opt/ci/provision > /var/log/ci-provision.log 2>&1 && ok=1
    cat /var/log/ci-provision.log > /dev/ttyS0
    if [ "$ok" = 1 ]; then
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        echo CI-IMAGE-OK > /dev/ttyS0 && break
        sleep 2
      done
    fi
    systemctl poweroff
  '';

  seed = let
    file = path: permissions: content: {inherit path permissions content;};
    userData = pkgs.writeText "user-data" ("#cloud-config\n"
      + builtins.toJSON {
        ssh_pwauth = false;
        users = [];
        write_files = [
          (file "/opt/ci/run" "0755" guestRun)
          (file "/opt/ci/drain" "0755" guestDrain)
          (file "/opt/ci/provision" "0755" guestProvision)
          (file "/opt/ci/image" "0755" guestImage)
          (file "/opt/ci/google-linux-signing-key.asc" "0644"
            (builtins.readFile ../../keys/google-linux-signing-key.asc))
          (file "/etc/systemd/system/ci-job.service" "0644" guestUnit)
        ];
        runcmd = ["/opt/ci/image"];
      });
    # Public resolvers: QEMU's own forwards to the host's, which is on the tailnet.
    network = pkgs.writeText "network-config" (builtins.toJSON {
      version = 2;
      ethernets.nic = {
        match.macaddress = mac;
        dhcp4 = true;
        dhcp4-overrides.use-dns = false;
        nameservers.addresses = cfg.dns;
      };
    });
    meta = pkgs.writeText "meta-data" "instance-id: ci-image\nlocal-hostname: ci\n";
  in
    pkgs.runCommand "ci-runner-seed.iso" {nativeBuildInputs = [pkgs.xorriso];} ''
      cp ${userData} user-data; cp ${network} network-config; cp ${meta} meta-data
      xorriso -as genisoimage -quiet -output $out -volid cidata -joliet -rock \
        user-data network-config meta-data
    '';

  # ----------------------------------------------------------------- the host

  qemu = lib.concatStringsSep " " [
    "${pkgs.qemu_kvm}/bin/qemu-system-x86_64"
    "-nodefaults -no-user-config -display none -no-reboot -serial stdio"
    "-machine q35,accel=kvm -cpu host,svm=off,vmx=off"
    "-smp ${toString cfg.cores} -m ${toString cfg.memoryMiB}"
    "-sandbox on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny"
    "-device virtio-rng-pci"
    "-netdev user,id=net,ipv6=off -device virtio-net-pci,netdev=net,mac=${mac}"
    "-device virtio-blk-pci,drive=disk"
  ];
  # The disk is thrown away, so nothing needs to be flushed to it.
  disk = path: "-drive if=none,id=disk,format=qcow2,cache=unsafe,discard=unmap,file=${path}";

  # Proves the IP filter is on: systemd only logs a warning when the kernel
  # cannot apply it, and the VM would then reach everything this host can.
  networkGuard = pkgs.writeShellApplication {
    name = "ci-runner-network-guard";
    runtimeInputs = [pkgs.python3Minimal];
    text = ''
      python3 - <<'PY'
      import socket, sys
      for host in ("127.0.0.1", "192.168.1.1", "100.100.100.100"):
          try:
              socket.socket(socket.AF_INET, socket.SOCK_DGRAM).sendto(b"x", (host, 9))
          except PermissionError:
              continue
          except OSError as error:
              sys.exit(f"cannot tell whether {host} is blocked: {error}")
          sys.exit(f"{host} is reachable: the IP filter is not active, not starting")
      PY
    '';
  };

  mint = pkgs.writeShellApplication {
    name = "ci-runner-mint";
    runtimeInputs = with pkgs; [curl jq coreutils];
    text = ''
      slot="$1"
      api() {
        curl -fsS --max-time 30 \
          -H @<(printf 'Authorization: Bearer %s\n' "$(cat "$CREDENTIALS_DIRECTORY/token")") \
          -H 'Accept: application/vnd.github+json' \
          -H 'Content-Type: application/json' "$@"
      }
      register() {
        local group body out
        # No fallback to the Default group: that one is open to every repository.
        # Refuse groups that are visible beyond the selected repositories.
        group="$(api "${cfg.apiUrl}/orgs/${cfg.organization}/actions/runner-groups?per_page=100" \
          | jq -er --arg g ${lib.escapeShellArg cfg.group} '
            .runner_groups[]
            | select(.name == $g
                and .visibility == "selected"
                and .allows_public_repositories == false)
            | .id')" || {
          echo "Runner group '${cfg.group}' is missing, allows public repos, or is not limited to selected repositories" >&2
          return 1
        }
        body="$(jq -cn --argjson g "$group" --arg n "${config.networking.hostName}-$slot-$(date +%s)" \
          --argjson l ${lib.escapeShellArg (builtins.toJSON cfg.labels)} \
          '{name: $n, runner_group_id: $g, labels: $l, work_folder: "../work"}')"
        out="${runDir}/$slot/jitconfig"
        api -X POST -d "$body" "${cfg.apiUrl}/orgs/${cfg.organization}/actions/runners/generate-jitconfig" \
          | jq -er .encoded_jit_config > "$out.new"
        chmod 0640 "$out.new"
        mv -f "$out.new" "$out"
      }
      # Retries here: a failed dependency would leave ci-runner@ down for good.
      until register; do
        echo "No registration from GitHub (network, token or group '${cfg.group}'); again in 60 s" >&2
        sleep 60
      done
    '';
  };

  runVm = pkgs.writeShellApplication {
    name = "ci-runner-vm";
    runtimeInputs = with pkgs; [qemu_kvm coreutils systemd];
    text = ''
      slot="$1"
      disk="${cfg.stateDir}/slots/$slot/disk.qcow2"
      rm -f "$disk"
      qemu-img create -q -f qcow2 -F qcow2 -b ${baseImage} "$disk"
      # systemd never forgets a restart by itself, so without this the delay
      # between two good jobs would also grow to RestartMaxDelaySec.
      (sleep ${toString healthySec} && systemd-notify RESTART_RESET=1) &
      exec ${qemu} ${disk "\"$disk\""} \
        -fw_cfg "name=opt/ci/jitconfig,file=${runDir}/$slot/jitconfig" \
        -monitor "unix:${runDir}/$slot/monitor,server=on,wait=off"
    '';
  };

  buildImage = pkgs.writeShellApplication {
    name = "ci-runner-image";
    runtimeInputs = with pkgs; [qemu_kvm curl coreutils gnugrep gnupg];
    text = ''
      cd ${cfg.stateDir}/image
      rm -f new.qcow2 console.log SHA256SUMS SHA256SUMS.gpg
      name=noble-server-cloudimg-amd64.img
      url=https://cloud-images.ubuntu.com/noble/current
      curl -fsS --retry 3 -o new.qcow2 "$url/$name"
      curl -fsS --retry 3 -o SHA256SUMS "$url/SHA256SUMS"
      curl -fsS --retry 3 -o SHA256SUMS.gpg "$url/SHA256SUMS.gpg"
      gpgv --keyring ${ubuntuCloudKeyring} SHA256SUMS.gpg SHA256SUMS
      sum="$(grep -F "*$name" SHA256SUMS | cut -d' ' -f1)"
      echo "$sum  new.qcow2" | sha256sum -c -
      qemu-img resize -q new.qcow2 ${toString cfg.diskGiB}G
      ${qemu} ${disk "new.qcow2"} \
        -drive if=none,id=seed,format=raw,readonly=on,file=${seed} \
        -device virtio-blk-pci,drive=seed | tee console.log
      if ! grep -q '^CI-IMAGE-OK' console.log; then
        rm -f new.qcow2
        echo "The image did not finish; see the log above. The old one stays." >&2
        exit 1
      fi
      # A rename: VMs already running keep the image they opened.
      mv new.qcow2 ${baseImage}
    '';
  };

  # stateDir lives under /scratch, which is owned by a normal user. tmpfiles
  # refuses to create a root-owned child below a user-owned directory (unsafe
  # path transition), so prepare the tree in a root oneshot instead.
  setupDirs = pkgs.writeShellApplication {
    name = "ci-runner-dirs";
    runtimeInputs = [pkgs.coreutils];
    text = let
      dir = mode: owner: path: ''
        install -d ${lib.escapeShellArg path}
        chown ${owner} ${lib.escapeShellArg path}
        chmod ${mode} ${lib.escapeShellArg path}
      '';
    in ''
      ${dir "0750" "root:${user}" cfg.stateDir}
      ${dir "0700" "${user}:${user}" "${cfg.stateDir}/image"}
      ${dir "0750" "root:${user}" "${cfg.stateDir}/slots"}
      ${lib.concatMapStringsSep "\n" (n: dir "0700" "${user}:${user}" "${cfg.stateDir}/slots/${n}") slots}
    '';
  };

  control = pkgs.writeShellApplication {
    name = "ci-runner";
    runtimeInputs = with pkgs; [socat systemd coreutils findutils];
    text = ''
      drains=(${lib.concatMapStringsSep " " (n: "${runDir}/${n}/drain") slots})
      units=(${lib.concatMapStringsSep " " (n: "ci-runner@${n}.service") slots})
      case "''${1:-}" in
        on)
          if [ ! -e ${baseImage} ]; then
            echo "Building the Ubuntu image first (journalctl -fu ci-runner-image)"
            systemctl start ci-runner-image.service
          elif ${imageIsStale}; then
            echo "The image is over a week old: rebuilding it in the background"
            systemctl start --no-block ci-runner-image.service
          fi
          rm -f "''${drains[@]}"
          systemctl start --no-block "''${units[@]}"
          ;;
        off)
          touch "''${drains[@]}"
          for slot in ${lib.concatStringsSep " " slots}; do
            if ! systemctl is-active -q "ci-runner@$slot.service" \
              || ! echo system_powerdown | socat - "UNIX-CONNECT:${runDir}/$slot/monitor" >/dev/null 2>&1; then
              # Not booted yet: no job to finish.
              systemctl stop "ci-runner@$slot.service" "ci-runner-mint@$slot.service"
            fi
          done
          echo "Idle runners stop now, busy ones after their job"
          ;;
        kill)
          touch "''${drains[@]}"
          systemctl stop "''${units[@]}" 'ci-runner-mint@*.service'
          ;;
        status) systemctl --no-pager list-units --all 'ci-runner*' ;;
        *) echo "usage: sudo ci-runner on|off|kill|status" >&2; exit 2 ;;
      esac
    '';
  };

  # `ci-runner on` only looks at the image's age once. This does it for runners
  # that stay on, through the same unit.
  refreshImage = pkgs.writeShellApplication {
    name = "ci-runner-image-refresh";
    runtimeInputs = with pkgs; [systemd coreutils findutils];
    text = ''
      on=0
      for slot in ${lib.concatStringsSep " " slots}; do
        # "activating" is a runner between two jobs. A drain file is `off`
        # waiting for a job to finish.
        case "$(systemctl show -P ActiveState "ci-runner@$slot.service")" in
          active | activating | reloading) [ -e "${runDir}/$slot/drain" ] || on=1 ;;
        esac
      done
      if [ "$on" = 0 ]; then
        echo "The runners are off: leaving the image alone"
      elif [ ! -e ${baseImage} ]; then
        echo "No image yet: leaving that to 'ci-runner on'"
      elif ${imageIsStale}; then
        echo "The image is over a week old: rebuilding it (journalctl -fu ci-runner-image)"
        systemctl start --no-block ci-runner-image.service
      else
        echo "The image is under a week old"
      fi
    '';
  };

  # What every unit here can do without.
  hardening = {
    CapabilityBoundingSet = "";
    LockPersonality = true;
    NoNewPrivileges = true;
    PrivateTmp = true;
    ProtectClock = true;
    ProtectControlGroups = true;
    ProtectHome = true;
    ProtectHostname = true;
    ProtectKernelLogs = true;
    ProtectKernelModules = true;
    ProtectKernelTunables = true;
    ProtectProc = "invisible";
    ProtectSystem = "strict";
    RestrictNamespaces = true;
    RestrictRealtime = true;
    RestrictSUIDSGID = true;
    SystemCallArchitectures = "native";
    UMask = "0077";
  };

  # Everything a process needs that runs a VM, and nothing else.
  sandbox =
    hardening
    // {
      User = user;
      Group = user;
      SupplementaryGroups = ["kvm"];
      DevicePolicy = "closed";
      DeviceAllow = ["/dev/kvm rw"];

      # Names still resolve on the host side, through nscd's socket.
      IPAddressDeny = [
        "localhost"
        "link-local"
        "multicast"
        "0.0.0.0/8"
        "10.0.0.0/8"
        "100.64.0.0/10"
        "172.16.0.0/12"
        "192.168.0.0/16"
        "::/0"
      ];
      ExecStartPre = lib.getExe networkGuard;

      # The desktop comes first, and a VM dies before anything else does.
      # Very low CPU/IO weight and nice keep CI work behind the desktop and
      # local builds.
      CPUWeight = 10;
      IOWeight = 10;
      Nice = 10;
      MemoryMax = "${toString (cfg.memoryMiB + 1024)}M";
      OOMScoreAdjust = 800;

      RestrictAddressFamilies = ["AF_UNIX" "AF_INET"];
    };
in {
  options.my.ciRunner = {
    enable = lib.mkEnableOption "disposable GitHub Actions runners, one Ubuntu VM per job";

    organization = lib.mkOption {
      type = lib.types.str;
      description = "GitHub organisation the runners register with.";
    };

    group = lib.mkOption {
      type = lib.types.str;
      description = ''
        Runner group in the organisation. The group decides which repositories
        may run code here, so it must exist and be limited to those.
      '';
    };

    labels = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "Labels a job's `runs-on` is matched against.";
    };

    tokenFile = lib.mkOption {
      type = lib.types.path;
      description = ''
        File with a fine-grained token for the organisation, with "Self-hosted
        runners: read and write" and nothing else.
      '';
    };

    stateDir = lib.mkOption {
      type = lib.types.path;
      description = ''
        Where the image and the VMs' disks live. No default: the root is a
        small tmpfs, so the host has to name a real disk. Nothing in it is
        worth keeping.
      '';
    };

    count = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1;
      description = "VMs, and so jobs, at a time.";
    };

    cores = lib.mkOption {
      type = lib.types.ints.positive;
      default = 4;
      description = "Virtual CPUs per VM.";
    };

    memoryMiB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 8192;
      description = "Memory per VM.";
    };

    diskGiB = lib.mkOption {
      type = lib.types.ints.positive;
      default = 40;
      description = "Largest size a VM's disk may grow to.";
    };

    dns = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = ["1.1.1.1" "9.9.9.9"];
      description = "Public resolvers for the VMs.";
    };

    dockerImages = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Images pulled into the VM image, so jobs need not.";
    };

    apiUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://api.github.com";
      internal = true;
      description = ''
        Base URL of the GitHub REST API that registrations are requested from.
        Only GitHub Enterprise Server needs another one (`https://HOST/api/v3`).
      '';
    };

    runnerVersion = lib.mkOption {
      type = lib.types.strMatching "[0-9]+\\.[0-9]+\\.[0-9]+";
      default = "2.339.1";
      description = ''
        Release of actions/runner installed in the image, without the `v`.
        GitHub stops sending jobs to runners that fall too far behind, so this
        has to follow https://github.com/actions/runner/releases.
      '';
    };

    runnerSha256 = lib.mkOption {
      type = lib.types.strMatching "[0-9a-f]{64}";
      default = "54f810059f43463d2caf9d57fec2fc04fab8f57fd207c6d77be57ff7f07ba11f";
      description = ''
        SHA-256 of `actions-runner-linux-x64-<runnerVersion>.tar.gz`, as
        published in the release notes. The image build fails on a mismatch.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    users = {
      users = {
        ${user} = {
          isSystemUser = true;
          group = user;
        };
        ${mintUser} = {
          isSystemUser = true;
          group = mintGroup;
        };
      };
      groups = {
        ${user} = {};
        ${mintGroup} = {};
      };
    };

    environment.systemPackages = [control];

    systemd = {
      # Daily, so that a day this machine was off does not cost a week. The
      # service only rebuilds an image that is a week old.
      timers.ci-runner-image-refresh = {
        description = "Keep the CI runners' image fresh while they are on";
        wantedBy = ["timers.target"];
        timerConfig = {
          OnCalendar = "daily";
          RandomizedDelaySec = "1h";
          Persistent = true;
        };
      };

      tmpfiles.rules =
        [
          "d ${runDir} 0750 root ${user} -"
        ]
        ++ lib.concatMap (n: [
          # Mint owns the slot (writes jitconfig); the VM's user group can
          # read the registration and create the QEMU monitor socket.
          "d ${runDir}/${n} 2770 ${mintUser} ${user} -"
        ])
        slots;

      services = {
        ci-runner-dirs = {
          description = "Prepare state directories for CI runners";
          unitConfig.RequiresMountsFor = [cfg.stateDir];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = lib.getExe setupDirs;
          };
        };

        ci-runner-image = {
          description = "Build the Ubuntu image the CI runners boot";
          requires = ["ci-runner-dirs.service"];
          wants = ["network-online.target"];
          after = ["ci-runner-dirs.service" "network-online.target"];
          unitConfig.RequiresMountsFor = [cfg.stateDir];
          restartIfChanged = false;
          serviceConfig =
            sandbox
            // {
              Type = "oneshot";
              ExecStart = lib.getExe buildImage;
              ReadWritePaths = ["${cfg.stateDir}/image"];
              TimeoutStartSec = "1h";
            };
        };

        ci-runner-image-refresh = {
          description = "Rebuild the CI runners' image when it is a week old and they are on";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe refreshImage;
          };
        };

        # The one unit that holds the organisation's token: it talks HTTPS to
        # GitHub and writes one file. No IP filter, apiUrl may be anywhere.
        "ci-runner-mint@" = {
          description = "Register CI runner %i for one job";
          wants = ["network-online.target"];
          after = ["network-online.target"];
          unitConfig.ConditionPathExists = "!${runDir}/%i/drain";
          restartIfChanged = false;
          serviceConfig =
            hardening
            // {
              Type = "oneshot";
              ExecStart = "${lib.getExe mint} %i";
              User = mintUser;
              Group = mintGroup;
              SupplementaryGroups = [user];
              LoadCredential = ["token:${toString cfg.tokenFile}"];
              ReadWritePaths = ["${runDir}/%i"];
              TimeoutStartSec = "infinity";

              MemoryDenyWriteExecute = true;
              PrivateDevices = true;
              RemoveIPC = true;
              # AF_UNIX: names resolve through nscd's socket.
              RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6"];
              SystemCallFilter = ["@system-service" "~@privileged"];
              SystemCallErrorNumber = "EPERM";
            };
        };

        "ci-runner@" = {
          description = "CI runner %i: one job in a fresh Ubuntu VM";
          requires = ["ci-runner-dirs.service" "ci-runner-mint@%i.service"];
          after = ["ci-runner-dirs.service" "ci-runner-mint@%i.service"];
          unitConfig = {
            ConditionPathExists = baseImage;
            RequiresMountsFor = [cfg.stateDir];
            StartLimitIntervalSec = 0;
          };
          # A rebuild must not end a running job.
          restartIfChanged = false;
          serviceConfig =
            sandbox
            // {
              # Not a ConditionPathExists: systemd skips those on an automatic
              # restart, so `off` would boot one more VM.
              ExecCondition = "${pkgs.coreutils}/bin/test ! -e ${runDir}/%i/drain";
              ExecStart = "${lib.getExe runVm} %i";
              # Every start costs a registration with the organisation, so a
              # VM that keeps dying slows down: 5 s, 13 s, 34 s, 1.5 min,
              # 4 min, then every 10 min. A VM that lives healthySec resets that
              # (runVm; needs systemd >= 258), and so does `ci-runner on`.
              Restart = "always";
              RestartSec = 5;
              RestartSteps = 5;
              RestartMaxDelaySec = 600;
              # The reset comes from a helper beside QEMU, not the main process.
              NotifyAccess = "all";
              TimeoutStopSec = 15;
              # A VM sees its own disk and the image, not the other VMs'.
              TemporaryFileSystem = ["${cfg.stateDir}:ro" "${runDir}:ro"];
              BindReadOnlyPaths = [baseImage];
              BindPaths = ["${cfg.stateDir}/slots/%i" "${runDir}/%i"];
            };
        };
      };
    };

    assertions = [
      {
        assertion = cfg.stateDir != "/var/lib" && !(lib.hasPrefix "/run" cfg.stateDir) && !(lib.hasPrefix "/tmp" cfg.stateDir);
        message = "my.ciRunner.stateDir must be on a real disk: a VM's disk fills a tmpfs.";
      }
      {
        assertion = config.services.nscd.enable;
        message = "my.ciRunner needs services.nscd: the image build cannot reach the host's resolver itself.";
      }
    ];
  };
}
