{
  config,
  pkgs,
  ...
}: {
  services.caddy = {
    enable = true;
    openFirewall = true;

    globalConfig = ''
      debug
      email me@example.com
      acme_dns cloudflare {$CLOUDFLARE_API_TOKEN}
    '';
  };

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
