{
  config,
  lib,
  ...
}: let
  cfg = config.my.zigbee2mqtt.pinNetwork;
  broker = import ./mqtt-broker.nix {inherit config;};
in {
  options.my.zigbee2mqtt.pinNetwork = {
    enable = lib.mkEnableOption ''
      pinning the Zigbee network identity instead of using Zigbee2MQTT's
      built-in default key. The 16-byte key is read at runtime from the
      `network_key` entry in secrets/services/zigbee2mqtt-secrets.age. Turning
      this on changes the network key and requires re-pairing every Zigbee
      device.
    '';

    panId = lib.mkOption {
      type = lib.types.ints.between 1 65534;
      default = 6754; # 0x1a62, Zigbee2MQTT's default
      defaultText = lib.literalExpression "6754";
      description = ''
        Zigbee PAN ID. Defaults to Zigbee2MQTT's own default; set a new value
        when changing the network identity. Not a secret (it is broadcast in
        beacons), so it lives here rather than in the age secret.
      '';
    };

    extPanId = lib.mkOption {
      type =
        lib.types.addCheck (lib.types.listOf (lib.types.ints.between 0 255))
        (l: builtins.length l == 8);
      default = [221 221 221 221 221 221 221 221]; # 0xdd x 8, Zigbee2MQTT's default
      defaultText = lib.literalExpression "[221 221 221 221 221 221 221 221]";
      description = ''
        Extended PAN ID as 8 bytes. Defaults to Zigbee2MQTT's own default; set
        a new value when changing the network identity. Not a secret.
      '';
    };
  };

  config = {
    assertions = [(broker.assertionFor "zigbee2mqtt")];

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
          server = "mqtt://127.0.0.1:${toString broker.port}";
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
          # Loopback only; Caddy proxies it behind Authelia (see the host's
          # my.services.zigbee2mqtt). The frontend can control devices and save
          # JS converters, so it must not be reachable unauthenticated.
          host = "127.0.0.1";
          port = 8321;
        };
        # Enable availability for HA
        advanced =
          {
            availability_timeout = 60;
          }
          // lib.optionalAttrs cfg.enable {
            # Zigbee2MQTT resolves the `!<file> <key>` form for network_key at
            # runtime. It does not do that for pan_id/ext_pan_id (they must be
            # plain values), which is why those two are Nix options instead.
            network_key = "!${config.age.secrets.zigbee2mqtt-secrets.path} network_key";
            pan_id = cfg.panId;
            ext_pan_id = cfg.extPanId;
          };
      };
    };

    # Exposure (firewall) is declared by the host via my.services.

    preservation.preserveAt."/persist" = {
      directories = [
        "/var/lib/zigbee2mqtt"
      ];
    };
  };
}
