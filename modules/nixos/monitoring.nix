_: {
  # Sysstat writes to /var/log/sa, which is already on persistent /var/log
  # on both hosts.
  services.sysstat.enable = true;

  services.netdata = {
    enable = true;
    enableAnalyticsReporting = false;

    config = {
      global = {
        "crash reports" = "off";
      };
      web = {
        "bind to" = "127.0.0.1:19999";
      };
      db = {
        "storage tiers" = "1";
        "dbengine tier 0 retention size" = "256MiB";
        "dbengine tier 0 retention time" = "14d";
      };
      ml = {
        "enabled" = "yes";
      };
      plugins = {
        "apps" = "yes";
      };
    };
  };

  # Keep Netdata state and dbengine data across reboots.
  # /var/log/netdata is under /var/log, which is already persistent.
  preservation.preserveAt."/persist".directories = [
    "/var/lib/netdata"
    "/var/cache/netdata"
  ];
}
