{
  config,
  pkgs,
  ...
}: let
  quadlet = import ./quadlet-defaults.nix;
  broker = import ./mqtt-broker.nix {inherit config;};

  # ialarm-mqtt's config is an encrypted user-supplied secret and requires
  # mqtt.username/mqtt.password to be present. Rewrite a runtime copy with the
  # broker account so the existing alarm/server settings stay untouched while
  # the broker credential stays out of the Nix store and git.
  #
  # The broker address is overwritten too, from the service catalogue, so the
  # secret no longer decides where the broker is. ialarm-mqtt's own template
  # writes mqtt.port as a string, hence the quotes.
  ialarmConfig = pkgs.writeShellScript "ialarm2mqtt-config" ''
    set -eu
    umask 077
    ${pkgs.coreutils}/bin/install -d -m 0700 /run/ialarm2mqtt
    tmp="$(${pkgs.coreutils}/bin/mktemp /run/ialarm2mqtt/config.XXXXXX)"
    trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT
    MQTT_PASSWORD="$(${pkgs.coreutils}/bin/cat ${config.age.secrets.mosquitto-ialarm2mqtt.path})" \
      ${pkgs.yq-go}/bin/yq -e '
        .mqtt.host = "${broker.hostFromContainer}"
        | .mqtt.port = "${toString broker.port}"
        | .mqtt.username = "ialarm2mqtt"
        | .mqtt.password = strenv(MQTT_PASSWORD)
      ' ${config.age.secrets.ialarm2mqtt-config.path} > "$tmp"
    ${pkgs.coreutils}/bin/chmod 0400 "$tmp"
    ${pkgs.coreutils}/bin/mv -f "$tmp" /run/ialarm2mqtt/config.yaml
    trap - EXIT
  '';
in {
  assertions = [(broker.assertionFor "ialarm2mqtt")];

  age.secrets.ialarm2mqtt-config = {
    rekeyFile = ../../secrets/services/ialarm2mqtt.age;
    mode = "0400";
  };

  virtualisation.quadlet.containers.ialarm2mqtt = quadlet.mkContainer {
    containerConfig = {
      # Pinned explicit release + digest; updates are deliberate Nix bumps
      # (see ./quadlet-defaults.nix).
      image = "docker.io/maxill1/ialarm-mqtt:v0.12.0@sha256:186a2a022b47122f45ee0cf57e821f1e6ce524f14c598818eda7db59d6cb3fb3";
      name = "ialarm2mqtt";

      volumes = [
        "/run/ialarm2mqtt/config.yaml:/config/config.yaml:ro"
      ];
    };
    # This one publishes to the MQTT broker, so order it after mosquitto too.
    after = ["mosquitto.service"];
  };

  systemd.services.ialarm2mqtt.serviceConfig.ExecStartPre = "${ialarmConfig}";
}
