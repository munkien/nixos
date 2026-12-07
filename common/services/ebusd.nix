{
  services.ebusd = {
    enable = true;
    device = "ens:192.168.88.248:9999";
    mqtt = {
      enable = true;
      host = "localhost";
      port = 1883;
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
    # raw frames. services.ebusd.readonly is left at its default (false), so
    # no --readonly is passed.
    extraArguments = [
      "--address=30"
      "--answer"
      "--enablehex"
      "--mqttjson"
      "--mqttretain"
      "--accesslevel=*"
      "--pollinterval=30"
    ];
  };
}
