# Workstation-only wifi credentials. Kept under secrets/hosts/<host>/ rather
# than secrets/common/, since no other host uses them.
{
  config,
  lib,
  pkgs,
  ...
}: let
  profiles = {
    "GL3-5G" = {
      connection = {
        id = "GL3-5G";
        type = "wifi";
        autoconnect = true;
      };
      wifi = {
        ssid = "sild-paa-daase";
        mode = "infrastructure";
      };
      wifi-security = {
        key-mgmt = "wpa-psk";
        psk = "$WIFI_PASS_5";
      };
      ipv4.method = "auto";
      ipv6.method = "auto";
    };
    "GL3" = {
      connection = {
        id = "GL3";
        type = "wifi";
        autoconnect = false;
      };
      wifi = {
        ssid = "sild-IoT";
        mode = "infrastructure";
      };
      wifi-security = {
        key-mgmt = "wpa-psk";
        psk = "$WIFI_PASS_24";
      };
      ipv4.method = "auto";
      ipv6.method = "auto";
    };
  };

  ini = pkgs.formats.ini {};
  profileTemplates = lib.mapAttrs (id: attrs: ini.generate id attrs) profiles;
in {
  age.secrets.wifi-gl3 = {
    rekeyFile = ../../secrets/hosts/pc-anders/wifi-gl3_env.age;
    owner = "root";
    mode = "0600";
  };

  networking.networkmanager.enable = true;

  # NixOS' ensureProfiles unit writes profiles and calls `nmcli connection
  # reload` *after* NetworkManager has started. At boot NetworkManager does not
  # autoconnect profiles added by that reload, so the workstation came up
  # without wifi until selected by hand (nixpkgs#548751). Write the profiles
  # before NetworkManager starts instead, so its normal autoconnect picks
  # GL3-5G up immediately. modules/nixos/wifi.nix sets wifi.iwd.autoconnect=false
  # so NetworkManager, not iwd, drives autoconnect from these profiles.
  systemd.services.networkmanager-wifi-profiles = {
    description = "Write NetworkManager wifi profiles before NetworkManager starts";
    wantedBy = ["multi-user.target"];
    before = ["NetworkManager.service" "network-online.target"];
    path = [pkgs.envsubst pkgs.coreutils];
    script =
      ''
        install -d -m 0755 /run/NetworkManager
        install -d -m 0700 /run/NetworkManager/system-connections
      ''
      + lib.concatStringsSep "\n" (lib.mapAttrsToList (
          id: template: ''
            envsubst -i ${template} > /run/NetworkManager/system-connections/${lib.escapeShellArg id}.nmconnection
          ''
        )
        profileTemplates);
    serviceConfig = {
      Type = "oneshot";
      EnvironmentFile = config.age.secrets.wifi-gl3.path;
      UMask = "0177";
    };
  };
}
