{config, ...}: let
  broker = import ./mqtt-broker.nix {inherit config;};
in {
  assertions = [(broker.assertionFor "mosquitto")];

  # Every MQTT client authenticates with its own password and explicit topic
  # ACLs. Anonymous access is disabled; the broker port stays exposed to LAN and
  # Tailscale via my.services.mosquitto.
  #
  # Home Assistant reads the MQTT password through the UI MQTT integration
  # (`.storage` is not declared in Nix). Its credential is provisioned at
  # /run/agenix/mosquitto-homeassistant.
  age.secrets = {
    mosquitto-homeassistant.rekeyFile = ../../secrets/services/mosquitto-homeassistant.age;
    mosquitto-ebusd.rekeyFile = ../../secrets/services/mosquitto-ebusd.age;
    mosquitto-zigbee2mqtt.rekeyFile = ../../secrets/services/mosquitto-zigbee2mqtt.age;
    mosquitto-frigate.rekeyFile = ../../secrets/services/mosquitto-frigate.age;
    mosquitto-ialarm2mqtt.rekeyFile = ../../secrets/services/mosquitto-ialarm2mqtt.age;
  };

  services.mosquitto = {
    enable = true;
    persistence = true;
    listeners = [
      {
        # No address: listen on all interfaces, matching the exposure the
        # host declares in my.services.mosquitto, which is also where the
        # port comes from. Authentication is what protects the broker.
        inherit (broker) port;
        settings = {
          allow_anonymous = false;
        };
        users = {
          # Broad access for Home Assistant: it owns discovery and publishes
          # commands/reads state for every broker-backed integration.
          homeassistant = {
            passwordFile = config.age.secrets.mosquitto-homeassistant.path;
            acl = ["readwrite #"];
          };

          ebusd = {
            passwordFile = config.age.secrets.mosquitto-ebusd.path;
            acl = [
              "readwrite ebusd/#"
              # Discovery config only, so a compromised bridge cannot publish
              # arbitrary Home Assistant state or commands.
              "write homeassistant/+/+/config"
              "write homeassistant/+/+/+/config"
            ];
          };

          zigbee2mqtt = {
            passwordFile = config.age.secrets.mosquitto-zigbee2mqtt.path;
            acl = [
              "readwrite zigbee2mqtt/#"
              "write homeassistant/+/+/config"
              "write homeassistant/+/+/+/config"
              "read homeassistant/status"
            ];
          };

          frigate = {
            passwordFile = config.age.secrets.mosquitto-frigate.path;
            # Frigate publishes no Home Assistant discovery.
            acl = ["readwrite frigate/#"];
          };

          ialarm2mqtt = {
            passwordFile = config.age.secrets.mosquitto-ialarm2mqtt.path;
            acl = [
              "readwrite ialarm/#"
              "write homeassistant/+/+/config"
              "write homeassistant/+/+/+/config"
            ];
          };
        };
      }
    ];
  };

  preservation.preserveAt."/persist" = {
    directories = [
      {
        directory = "/var/lib/mosquitto";
        user = "mosquitto";
        group = "mosquitto";
        mode = "0750";
      }
    ];
  };

  systemd.tmpfiles.rules = [
    "d /var/lib/mosquitto 0750 mosquitto mosquitto - -"
  ];

  # Exposure (firewall) is declared by the host via my.services.
}
