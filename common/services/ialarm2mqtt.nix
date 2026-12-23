{
  config,
  pkgs,
  ...
}: let
  # ialarm-mqtt's config is an encrypted user-supplied secret and requires
  # mqtt.username/mqtt.password to be present. Rewrite a runtime copy with the
  # broker account so the existing alarm/server settings stay untouched while
  # the broker credential stays out of the Nix store and git.
  ialarmConfig = pkgs.writeShellScript "ialarm2mqtt-config" ''
    set -eu
    umask 077
    ${pkgs.coreutils}/bin/install -d -m 0700 /run/ialarm2mqtt
    tmp="$(${pkgs.coreutils}/bin/mktemp /run/ialarm2mqtt/config.XXXXXX)"
    trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT
    MQTT_PASSWORD="$(${pkgs.coreutils}/bin/cat ${config.age.secrets.mosquitto-ialarm2mqtt.path})" \
      ${pkgs.yq-go}/bin/yq -e '
        .mqtt.username = "ialarm2mqtt"
        | .mqtt.password = strenv(MQTT_PASSWORD)
      ' ${config.age.secrets.ialarm2mqtt-config.path} > "$tmp"
    ${pkgs.coreutils}/bin/chmod 0400 "$tmp"
    ${pkgs.coreutils}/bin/mv -f "$tmp" /run/ialarm2mqtt/config.yaml
    trap - EXIT
  '';
in {
  age.secrets.ialarm2mqtt-config = {
    rekeyFile = ../../secrets/services/ialarm2mqtt.age;
    mode = "0400";
  };

  virtualisation.quadlet.containers.ialarm2mqtt = {
    containerConfig = {
      image = "docker.io/maxill1/ialarm-mqtt:v0.12.0";
      name = "ialarm2mqtt";

      volumes = [
        "/run/ialarm2mqtt/config.yaml:/config/config.yaml:ro"
      ];
    };
    # arion wired every container behind network-online.target; quadlet adds no
    # ordering. Restored explicitly -- this one publishes to the MQTT broker.
    unitConfig = {
      After = ["network-online.target" "mosquitto.service"];
      Wants = ["network-online.target" "mosquitto.service"];
    };
  };

  systemd.services.ialarm2mqtt.serviceConfig.ExecStartPre = "${ialarmConfig}";
}
