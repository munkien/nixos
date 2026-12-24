{
  config,
  inputs,
  lib,
  ...
}: {
  # Tailscale configuration
  services.tailscale = {
    enable = lib.mkDefault true;
    useRoutingFeatures = "client";
    authKeyFile = config.age.secrets.tailscale-authkey.path;
    # Normal sshd handles SSH; Tailscale SSH bypasses it and authorises from
    # the tailnet ACL alone. Set --ssh=false to converge nodes that had it on.
    extraUpFlags = ["--accept-dns=true"];
    extraSetFlags = ["--ssh=false"];
  };

  age.secrets.tailscale-authkey = {
    rekeyFile = "${inputs.self}/secrets/common/tailscale.age";
    mode = "0400";
  };

  networking.firewall = {
    # tailscale0 is not trusted: tailnet exposure is port-scoped through
    # my.services (tailnetPort) and normal allowed ports, just like LAN.
    allowedUDPPorts = [config.services.tailscale.port];
  };
}
