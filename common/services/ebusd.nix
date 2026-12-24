{
  config,
  pkgs,
  lib,
  ...
}: let
  ebusd = config.services.ebusd;
  broker = import ./mqtt-broker.nix {inherit config;};

  # The upstream module puts the MQTT password directly in ExecStart, which
  # would place a credential in the Nix store and process arguments. Rebuild
  # the same argument list here and hand the credential over in the
  # environment instead: ebusd reads every long option from EBUSD_<OPTION>
  # (checked against 26.1), and /proc/<pid>/environ is readable only by the
  # service user and root, whereas /proc/<pid>/cmdline is world-readable --
  # and Glances serves process command lines to the LAN.
  ebusdArgs = lib.cli.toCommandLineShellGNU {} (
    lib.foldr (a: b: a // b) {} [
      {
        inherit (ebusd) device port configpath scanconfig readonly;
        foreground = true;
        updatecheck = "off";
        log = lib.mapAttrsToList (name: value: "${name}:${value}") ebusd.logs;
        mqttretain = ebusd.mqtt.retain;
      }
      (lib.optionalAttrs ebusd.mqtt.enable {
        mqtthost = ebusd.mqtt.host;
        mqttport = ebusd.mqtt.port;
        mqttuser = ebusd.mqtt.user;
      })
      (lib.optionalAttrs ebusd.mqtt.home-assistant {
        mqttint = "${ebusd.package}/etc/ebusd/mqtt-hassio.cfg";
        mqttjson = true;
      })
    ]
  );

  ebusdScript = pkgs.writeShellScript "ebusd-service" ''
    set -eu
    EBUSD_MQTTPASS="$(${pkgs.coreutils}/bin/cat "''${CREDENTIALS_DIRECTORY}/mqtt-password")"
    export EBUSD_MQTTPASS
    exec ${ebusd.package}/bin/ebusd ${ebusdArgs} ${lib.escapeShellArgs ebusd.extraArguments}
  '';
in {
  assertions = [(broker.assertionFor "ebusd")];

  services.ebusd = {
    enable = true;
    device = "ens:192.168.88.248:9999";
    mqtt = {
      enable = true;
      host = "localhost";
      inherit (broker) port;
      home-assistant = true;
      user = "ebusd";
      password = "";
      retain = true;
    };
    # This host acts as a Vaillant Remote 1 (VRC-class controller): it claims
    # master address 30, which is the master paired with slave 35, the address
    # Vaillant devices use for Remote 1. --answer makes ebusd respond to scans
    # from other masters on the bus (indexed/identification requests), and
    # --enablehex unlocks the raw hex/inject/answer commands needed to write
    # raw frames and to register answers at startup. services.ebusd.readonly
    # is left at its default (false), so no --readonly is passed.
    #
    # --localhost: the command port (8888) accepts raw frame injection with
    # --accesslevel=*, and its only clients are ebusctl below and Home
    # Assistant's shell_command, both on 127.0.0.1. Without it the port is
    # reachable from every trusted interface, i.e. the whole tailnet.
    extraArguments = [
      "--localhost"
      "--address=30"
      "--answer"
      "--enablehex"
      "--mqttjson"
      "--mqttretain"
      "--accesslevel=*"
      "--pollinterval=30"
    ];
  };

  # The VR 92 identification string must be registered with a running ebusd,
  # and the answer table lives only in memory (`ProtocolHandler::setAnswer`).
  # Nothing on disk survives the process, so without this the fake remote
  # disappears on every restart and the VRC 720 reports "Remote 1 missing"
  # until someone re-runs `ebusctl answer` by hand.
  #
  # The frame is the answer to the `b5 09` identification read: PB SB 07 04,
  # then MF=Vaillant, ID=VR_92, SW=0514, HW=1204. Keep this in step with
  # ebusd's own scan string for address 35, or the 720 will see a mismatch.
  #
  # ebusctl must run after the daemon is listening, and it must not be able to
  # fail the unit: if ebusd is up but the bus is briefly unreachable, the
  # remote would come back on the next scan anyway, and killing the service
  # would take the whole bus down with it.
  systemd.services.ebusd = {
    path = [config.services.ebusd.package];
    serviceConfig = {
      ExecStart = lib.mkForce ebusdScript;
      LoadCredential = ["mqtt-password:${config.age.secrets.mosquitto-ebusd.path}"];
      ExecStartPost = pkgs.writeShellScript "ebusd-register-vr92" ''
        set -eu
        # The command port is opened once the bus handler has started. Retry
        # briefly rather than race it: a failed connection here is normal during
        # startup, not an error.
        for attempt in $(seq 1 30); do
          if ${lib.getExe' config.services.ebusd.package "ebusctl"} answer -d 35 0704 b556525f393205141204; then
            echo "ebusd-register-vr92: VR_92 identification registered on address 35"
            exit 0
          fi
          sleep 1
        done
        echo "ebusd-register-vr92: could not register VR_92 identification after 30 attempts" >&2
        exit 0
      '';
    };
  };
}
