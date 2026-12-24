{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.my.backup;

  # Where rclone's working copy of its config lives. Jottacloud rotates its
  # refresh token every time rclone renews the session, and rclone has to write
  # the new one back. The agenix copy is read-only, so backing up straight from
  # it works until the first renewal and then fails for good. The secret only
  # seeds this file, once.
  rcloneState = "/var/lib/restic-rclone";
  rcloneConfig = "${rcloneState}/rclone.conf";

  # Consistent copies of the SQLite databases. Copying a live database file
  # mid-write gives a backup that may not open; `.backup` takes a proper
  # snapshot through SQLite itself. The staging directory is deliberately not
  # preserved: it only exists for the duration of a backup.
  sqliteStaging = "/persist/var/backup/sqlite";
  sqliteSnapshot = pkgs.writeShellScript "backup-sqlite-snapshot" ''
    set -eu
    # Start empty so a database that is temporarily missing cannot leave an
    # older snapshot behind to be backed up in its place.
    ${pkgs.coreutils}/bin/rm -rf ${sqliteStaging}
    ${pkgs.coreutils}/bin/install -d -m 0700 ${sqliteStaging}
    snapshot() {
      if [ -f "$1" ]; then
        ${pkgs.sqlite}/bin/sqlite3 "$1" ".backup '${sqliteStaging}/$2'"
      fi
    }
    snapshot /persist/var/lib/homeassistant/home-assistant_v2.db homeassistant.db
    snapshot /persist/var/lib/authelia/db.sqlite3 authelia.db
  '';
in {
  options.my.backup = {
    enable = lib.mkEnableOption ''
      the daily restic backup of service state to Jottacloud. Requires two
      agenix secrets to exist (and to be rekeyed):
        secrets/services/restic-password.age   -- the repository password
        secrets/services/rclone-jottacloud.age -- an rclone.conf with a
                                                  [jottacloud] remote
    '';

    repository = lib.mkOption {
      type = lib.types.str;
      default = "rclone:jottacloud:restic/${config.networking.hostName}";
      description = "restic repository. The default uses the [jottacloud] rclone remote.";
    };

    paths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      description = "Directories to back up.";
    };
  };

  config = lib.mkMerge [
    {
      # What would hurt to lose. Declared even while the backup is disabled so
      # the list is reviewed together with the services it belongs to.
      #
      #   homeassistant  .storage: every integration, helper and dashboard
      #   authelia       users' TOTP secrets
      #   zigbee2mqtt    database.db + coordinator_backup.json: without them
      #                  every Zigbee device has to be re-paired
      #   omada          the controller's MongoDB (sites, adopted devices)
      #   mosquitto      retained messages
      #   matterjs       Matter fabric credentials
      #   frigate        recordings (/media/frigate) are deliberately excluded;
      #                  the local database/cache under /var/lib/frigate is not
      #                  backed up either, since it is only useful with them and
      #                  its config is declared in this repo.
      my.backup.paths = [
        "/persist/var/lib/homeassistant"
        "/persist/var/lib/authelia"
        "/persist/var/lib/zigbee2mqtt"
        "/persist/var/lib/omada"
        "/persist/var/lib/mosquitto"
        "/persist/var/lib/matterjs"
        sqliteStaging
      ];
    }

    (lib.mkIf cfg.enable {
      age.secrets = {
        restic-password = {
          rekeyFile = ../../secrets/services/restic-password.age;
          mode = "0400";
        };
        rclone-jottacloud = {
          rekeyFile = ../../secrets/services/rclone-jottacloud.age;
          mode = "0400";
        };
      };

      preservation.preserveAt."/persist".directories = [
        {
          directory = rcloneState;
          mode = "0700";
        }
      ];

      systemd.services.restic-rclone-seed = {
        description = "Seed rclone's writable config from the agenix secret";
        before = ["restic-backups-services.service"];
        requiredBy = ["restic-backups-services.service"];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = pkgs.writeShellScript "restic-rclone-seed" ''
            set -eu
            ${pkgs.coreutils}/bin/install -d -m 0700 ${rcloneState}
            if [ ! -s ${rcloneConfig} ]; then
              ${pkgs.coreutils}/bin/install -m 0600 ${config.age.secrets.rclone-jottacloud.path} ${rcloneConfig}
            fi
          '';
        };
      };

      services.restic.backups.services = {
        inherit (cfg) repository paths;
        passwordFile = config.age.secrets.restic-password.path;
        rcloneConfigFile = rcloneConfig;
        initialize = true;

        # The live SQLite files are replaced by the snapshots in sqliteStaging.
        exclude = [
          "/persist/var/lib/homeassistant/home-assistant_v2.db*"
          "/persist/var/lib/authelia/db.sqlite3*"
          "/persist/var/lib/omada/logs"
          "/persist/var/lib/zigbee2mqtt/log"
        ];
        backupPrepareCommand = "${sqliteSnapshot}";
        # The snapshots contain service secrets; do not leave them on disk
        # between runs (postStop also runs when the backup fails).
        backupCleanupCommand = "${pkgs.coreutils}/bin/rm -rf ${sqliteStaging}";

        timerConfig = {
          OnCalendar = "03:30";
          RandomizedDelaySec = "30m";
          # Run at next boot if the host was off at 03:30.
          Persistent = true;
        };

        pruneOpts = [
          "--keep-daily 7"
          "--keep-weekly 4"
          "--keep-monthly 6"
        ];
      };
    })
  ];
}
