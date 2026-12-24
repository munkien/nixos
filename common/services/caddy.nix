{
  config,
  pkgs,
  ...
}: {
  services.caddy = {
    enable = true;
    openFirewall = true;

    # {env.…} is resolved at runtime. {$…} is substituted when the Caddyfile is
    # adapted, which writes the token in plaintext into Caddy's autosave.json
    # under the (now persisted) data directory.
    #
    # Keep the admin API off the TCP stack: on the default localhost:2019 any
    # local process (or a container sharing the host netns) could POST /load,
    # strip forward_auth, or read the Cloudflare token via {env.*}.
    globalConfig = ''
      admin unix//run/caddy/admin.sock|0600
      acme_dns cloudflare {env.CLOUDFLARE_API_TOKEN}
    '';
  };

  # Directory for the 0600 admin socket; owned by caddy, removed when stopped.
  systemd.services.caddy.serviceConfig.RuntimeDirectory = "caddy";

  # Caddy keeps its ACME account and issued certificates here. On a tmpfs root
  # they were thrown away on every boot and re-issued, which runs into Let's
  # Encrypt's limit of 5 duplicate certificates per week after a few reboots.
  preservation.preserveAt."/persist".directories = [
    {
      directory = "/var/lib/caddy";
      user = "caddy";
      group = "caddy";
      mode = "0700";
    }
  ];

  age.secrets."caddy-env" = {
    rekeyFile = ../../secrets/services/caddy-env.age;
    mode = "0400";
    owner = "caddy";
    group = "caddy";
  };
  systemd.services.caddy.serviceConfig.EnvironmentFile = config.age.secrets."caddy-env".path;

  services.caddy.package = pkgs.caddy.withPlugins {
    plugins = ["github.com/caddy-dns/cloudflare@v0.2.4"];
    # Hash of the xcaddy-generated plugin source. Upstream v0.2.4 of the
    # Cloudflare DNS module was re-tagged, so the old hash stopped matching
    # and every comin build failed with a fixed-output mismatch.
    hash = "sha256-rpvV/CHi6aqTqJbMtoSDuOUIENkhOdXwbOiXtOkJEmw=";
  };
}
