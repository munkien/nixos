{config, ...}: {
  age.secrets.zigbee2mqtt-secrets = {
    name = "zigbee2mqtt-secrets.yaml";
    rekeyFile = ../../secrets/services/zigbee2mqtt-secrets.age;
    owner = "zigbee2mqtt";
    group = "zigbee2mqtt";
    mode = "0400";
  };

  services.zigbee2mqtt = {
    enable = true;
    settings = {
      mqtt = {
        base_topic = "zigbee2mqtt";
        server = "mqtt://127.0.0.1:1883";
        user = "zigbee2mqtt";
        # Referenced at runtime so the password stays out of the Nix store
        # and out of Zigbee2MQTT's persisted configuration.yaml.
        password = "!${config.age.secrets.zigbee2mqtt-secrets.path} mqtt_password";
      };
      homeassistant = {
        enabled = true;
      };
      serial = {
        adapter = "ezsp";
        port = "/dev/serial/by-id/usb-1a86_USB_Serial-if00-port0";
      };
      availability = {
        enabled = true;
      };
      frontend = {
        port = 8321;
      };
      # Enable availability for HA
      advanced.availability_timeout = 60;
    };
  };

  # Exposure (firewall) is declared by the host via my.services.

  preservation.preserveAt."/persist" = {
    directories = [
      "/var/lib/zigbee2mqtt"
    ];
  };
}
