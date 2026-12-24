_: {
  # 1. Enable the native NixOS Fail2ban service
  services.fail2ban = {
    enable = true;

    # Never ban your own local networks or Tailscale clients
    ignoreIP = [
      "127.0.0.0/8"
      "10.0.0.0/8"
      "192.168.0.0/16"
      # Tailscale clients: CGNAT IPv4 range and Tailscale's IPv6 ULA prefix
      "100.64.0.0/10"
      "fd7a:115c:a1e0::/48"
    ];

    # 2. Define the jail targeting your Caddy logs
    jails.caddy = {
      settings = {
        enabled = true;
        # All ports, all protocols. The default multiport action bans TCP
        # 80/443 only, and Caddy also serves HTTP/3 on UDP 443, so a banned
        # client could simply carry on over QUIC.
        banaction = "iptables-allports";
        filter = "caddy-custom";
        # NixOS sets [DEFAULT] backend = systemd for journald jails. Left to
        # inherit it, this jail ignores logpath and never matches Caddy's files.
        backend = "auto";
        logpath = "/var/log/caddy/*.log";
        maxretry = 5;
        findtime = 600;
        bantime = 3600;
      };
    };
  };

  # 3. Declaratively create the regex filter for Caddy
  # This catches 401, 403, 404, and 429 HTTP errors in Caddy's JSON logs
  environment.etc."fail2ban/filter.d/caddy-custom.conf".text = ''
    [Definition]
    failregex = ^.*"remote_ip":"<HOST>".*"status":(?:401|403|404|429).*$
    ignoreregex =
  '';
}
