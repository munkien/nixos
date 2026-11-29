{config, ...}: {
  age.secrets.ialarm2mqtt-config = {
    rekeyFile = ../../secrets/services/ialarm2mqtt.age;
    mode = "0444";
  };

  virtualisation.quadlet.containers.ialarm2mqtt = {
    containerConfig = {
      image = "docker.io/maxill1/ialarm-mqtt:v0.12.0";
      name = "ialarm2mqtt";

      volumes = [
        "${config.age.secrets.ialarm2mqtt-config.path}:/config/config.yaml:ro"
      ];
    };
    # arion wired every container behind network-online.target; quadlet adds no
    # ordering. Restored explicitly -- this one publishes to the MQTT broker.
    unitConfig = {
      After = ["network-online.target"];
      Wants = ["network-online.target"];
    };
  };
}
