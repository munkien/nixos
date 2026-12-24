_: {
  services.glances = {
    enable = true;
    # The web UI has no authentication. Bind it to loopback and expose it
    # through Caddy behind Authelia via the host's my.services.glances.
    openFirewall = false;
    extraArgs = ["--webserver" "--bind" "127.0.0.1"];
  };
}
