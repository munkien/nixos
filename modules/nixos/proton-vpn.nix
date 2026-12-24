{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.my.protonVpn;

  # Policy routing for torrent traffic only.
  #
  # The design deliberately does NOT touch the default route. pc-anders runs
  # Tailscale with --accept-dns, and it is a gaming desktop whose traffic should
  # use the physical link. So the tunnel gets its own routing table, and only
  # packets from the torrent client's uid are steered into it.
  #
  # `table = "off"` is the load-bearing setting: wg-quick installs no routes at
  # all, so bringing proton0 up cannot capture the host. The single route into
  # proton0 is added by hand below, into table 100.
  tableId = 100;

  # Torrent traffic is identified by uid, not by fwmark. A uid rule cannot be
  # bypassed by the application choosing a different socket, because the kernel
  # evaluates it per packet.
  #
  # This matches ONLY the dedicated qbittorrent service account, which is why
  # the client runs headless under services.qbittorrent rather than from the
  # desktop session. Matching the interactive user (uid 1000) would have
  # constrained every process that user runs -- browsers, git, Steam -- to the
  # VPN, which is not what "torrent traffic only" means.
  torrentUser = "qbittorrent";

  # Deliberately in the low part of the system range, well clear of the block
  # NixOS allocates dynamically. The first attempt left uid null and pinned 989
  # instead: 989 is where sshd lands, so the two accounts collided and the
  # killswitch would have matched sshd as well. Nothing below ~300 is handed out
  # automatically, so this cannot be taken from another account.
  torrentUid = config.users.users.${torrentUser}.uid;

  ip = "${pkgs.iproute2}/bin/ip";
  iptables = "${pkgs.iptables}/bin/iptables";
  ip6tables = "${pkgs.iptables}/bin/ip6tables";
  chain = "proton-torrent";
in {
  options.my.protonVpn = {
    enable = lib.mkEnableOption "Proton VPN WireGuard tunnel for torrent traffic";

    endpoint = lib.mkOption {
      type = lib.types.str;
      example = "45.83.126.1:51820";
      description = "Proton VPN server endpoint (host:port).";
    };

    peerPublicKey = lib.mkOption {
      type = lib.types.str;
      description = "Proton VPN server public key.";
    };

    address = lib.mkOption {
      type = lib.types.str;
      default = "10.2.0.2/32";
      description = "Tunnel address assigned by Proton VPN.";
    };

    listenPort = lib.mkOption {
      type = lib.types.port;
      default = 51413;
      description = ''
        qBittorrent's torrenting port. It is permitted only on proton0 and
        dropped everywhere else, which is what makes the tunnel fail closed.
      '';
    };

    webuiPort = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "qBittorrent web UI port, reachable on localhost only.";
    };

    downloadDir = lib.mkOption {
      type = lib.types.path;
      description = ''
        Where qBittorrent saves downloads. Created group-writable for the
        torrent group so the configured owner can manage the files, since the
        client itself runs as a separate system account.
      '';
    };

    downloadOwner = lib.mkOption {
      type = lib.types.str;
      description = ''
        User that owns the download directory. Must be an existing account on
        the host; kept explicit so the shared module does not assume a username.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # Only the private key is a secret; endpoint and public key are not.
    age.secrets.proton-wg = {
      # Relative path, like every other module here. agenix-rekey resolves
      # rekeyFile through the flake source, so an absolute path built from
      # config would point at the working tree and fail with "doesn't exist.
      # Have you added it to git?".
      rekeyFile = ../../secrets/services/proton-wg.age;
      mode = "0400";
      # wg-quick reads this as root at boot. Keep the torrent daemon out.
    };

    users.users.${torrentUser} = {
      isSystemUser = true;
      group = torrentUser;

      # Explicit, because a null uid is "picked on activation", which is how the
      # collision above happened. 200 sits in the static range NixOS reserves
      # for declared accounts, so it is never allocated automatically.
      uid = 200;

      home = "/var/lib/qBittorrent";
    };
    users.groups.${torrentUser} = {};

    # The WebUI password (set on first login, see below), the torrent list and
    # the resume data all live here. On a tmpfs root they were lost on every
    # boot.
    preservation.preserveAt."/persist".directories = [
      {
        directory = "/var/lib/qBittorrent";
        user = torrentUser;
        group = torrentUser;
        mode = "0750";
      }
    ];

    # The client itself. nixpkgs provides a hardened unit, so there is no reason
    # to hand-roll one.
    services.qbittorrent = {
      enable = true;
      inherit (cfg) webuiPort;
      torrentingPort = cfg.listenPort;
      user = torrentUser;
      group = torrentUser;

      # openFirewall stays false: the port is opened on proton0 only, below.
      # Opening it globally would let inbound peers reach the host over the
      # physical link, defeating the point.
      openFirewall = false;

      serverConfig = {
        LegalNotice.Accepted = true;
        BitTorrent.Session = {
          # Bind outgoing connections to the tunnel. The kernel uid rule
          # already forces this, but telling qBittorrent makes the intent
          # explicit and makes it fail loudly if the interface is absent.
          Interface = "proton0";
          InterfaceName = "proton0";
          Port = cfg.listenPort;
        };
        Preferences = {
          WebUI = {
            # Bound to loopback: the web UI is then reachable at
            # http://localhost:8080 but never from the network or the tunnel.
            Address = "127.0.0.1";
            Port = cfg.webuiPort;
            # Set a password on first login; the PKDF2 hash has to be generated
            # by qBittorrent itself, so it cannot be declared here.
            LocalHostAuth = true;
          };
          Downloads.SavePath = cfg.downloadDir;
        };
      };
    };

    # nixpkgs' qbittorrent unit sets PrivateUsers = true. That places the
    # service in a user namespace which remaps uids, so iptables would no longer
    # match --uid-owner against the host uid and the killswitch below would be
    # silently inert. Turning it off is the price of uid-based isolation; the
    # remaining sandboxing (ProtectHome, ProtectSystem, system call filter)
    # stays in place.
    systemd = {
      services.qbittorrent = {
        serviceConfig = {
          PrivateUsers = lib.mkForce false;

          # nixpkgs sets ProtectHome = "yes", which hides the configured
          # download directory under /home. Mount an empty tmpfs on /home and
          # bind-mount only the download directory back in, read-write. This
          # also bypasses the 0700 home directory without loosening it.
          ProtectHome = lib.mkForce "tmpfs";
          BindPaths = [cfg.downloadDir];
          # The Proton WireGuard key lives in /run/agenix and is only for
          # root's wg-quick, never for the network-facing torrent client.
          InaccessiblePaths = ["/run/agenix" "/run/agenix.d"];
        };

        # The client needs the tunnel up; without it there is nothing to route
        # to.
        after = ["wg-quick-proton0.service"];
        wants = ["wg-quick-proton0.service"];
      };

      # Shared download directory. The client runs as its own account, so the
      # desktop user needs group access to manage what it fetches.
      tmpfiles.rules = [
        "d ${cfg.downloadDir} 2775 ${cfg.downloadOwner} ${torrentUser} - -"
      ];
    };

    networking = {
      wg-quick.interfaces.proton0 = {
        address = [cfg.address];
        privateKeyFile = config.age.secrets.proton-wg.path;

        # No routes, no DNS. Both would capture the host -- see the header.
        table = "off";
        # `dns` is intentionally left unset: wg-quick would replace the
        # resolver system-wide, which breaks Tailscale's --accept-dns and
        # leaks lookups.

        peers = [
          {
            publicKey = cfg.peerPublicKey;
            inherit (cfg) endpoint;

            # The Proton config shipped AllowedIPs = 0.0.0.0/0, ::/0, i.e. a
            # full-tunnel. Narrowed here to the tunnel network so the kernel
            # does not consider the physical link's traffic eligible for
            # proton0.
            allowedIPs = ["10.2.0.0/16"];

            persistentKeepalive = 25;
          }
        ];
      };

      # Killswitch.
      #
      # iptables, not nftables: this host runs Docker and libvirt, both of which
      # manage iptables directly, and nixpkgs documents that enabling nftables
      # alongside them breaks container and VM networking.
      firewall = {
        interfaces.proton0 = {
          allowedTCPPorts = [cfg.listenPort];
          allowedUDPPorts = [cfg.listenPort];
        };

        # extraCommands re-runs on every firewall reload, so every rule must be
        # safe to apply repeatedly. The chain is flushed on entry for that
        # reason, and because NixOS only flushes its own nixos-fw* chains.
        extraCommands = ''
          ${iptables} -N ${chain} 2>/dev/null || true
          ${iptables} -F ${chain}
          # Loopback must be allowed or the WebUI is unreachable: its replies to
          # a browser on localhost are sent by the torrent uid over `lo`, which
          # the REJECT below otherwise drops (the connection just timed out).
          ${iptables} -A ${chain} -o lo -j RETURN
          ${iptables} -A ${chain} -o proton0 -j RETURN
          ${iptables} -A ${chain} -j REJECT
          ${iptables} -C OUTPUT -m owner --uid-owner ${toString torrentUid} -j ${chain} 2>/dev/null \
            || ${iptables} -A OUTPUT -m owner --uid-owner ${toString torrentUid} -j ${chain}

          # IPv6 is not routed through the tunnel, so fail closed: the torrent
          # uid may only use loopback (and proton0, should it ever get IPv6).
          ${ip6tables} -N ${chain} 2>/dev/null || true
          ${ip6tables} -F ${chain}
          ${ip6tables} -A ${chain} -o lo -j RETURN
          ${ip6tables} -A ${chain} -o proton0 -j RETURN
          ${ip6tables} -A ${chain} -j REJECT
          ${ip6tables} -C OUTPUT -m owner --uid-owner ${toString torrentUid} -j ${chain} 2>/dev/null \
            || ${ip6tables} -A OUTPUT -m owner --uid-owner ${toString torrentUid} -j ${chain}
        '';

        extraStopCommands = ''
          ${iptables} -D OUTPUT -m owner --uid-owner ${toString torrentUid} -j ${chain} 2>/dev/null || true
          ${iptables} -F ${chain} 2>/dev/null || true
          ${iptables} -X ${chain} 2>/dev/null || true
          ${ip6tables} -D OUTPUT -m owner --uid-owner ${toString torrentUid} -j ${chain} 2>/dev/null || true
          ${ip6tables} -F ${chain} 2>/dev/null || true
          ${ip6tables} -X ${chain} 2>/dev/null || true
        '';
      };
    };

    # Route only the torrent uid's traffic into proton0.
    systemd.services.proton0-policy-routing = {
      description = "Route torrent traffic through the Proton VPN tunnel";
      wantedBy = ["multi-user.target"];
      after = ["wg-quick-proton0.service"];
      bindsTo = ["wg-quick-proton0.service"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -eu
        # Idempotent: re-running must not stack duplicate rules or routes.
        ${ip} route replace default dev proton0 table ${toString tableId}
        ${ip} rule del uidrange ${toString torrentUid}-${toString torrentUid} table ${toString tableId} 2>/dev/null || true
        ${ip} rule add uidrange ${toString torrentUid}-${toString torrentUid} table ${toString tableId} priority 500
      '';
      preStop = ''
        ${ip} rule del uidrange ${toString torrentUid}-${toString torrentUid} table ${toString tableId} 2>/dev/null || true
        ${ip} route flush table ${toString tableId} 2>/dev/null || true
      '';
    };

    # The web UI is deliberate loopback-only, so there is nothing to expose.
    # The key is never read through the store, which is world-readable;
    # referencing the agenix path at runtime is what keeps it out.

    assertions = [
      {
        assertion = config.networking.firewall.enable;
        message = "my.protonVpn.enable requires networking.firewall.enable: the killswitch is the firewall.";
      }
      {
        # extraCommands only exists on the iptables backend. Enabling nftables
        # here would silently drop the killswitch *and* break Docker/libvirt.
        assertion = !config.networking.nftables.enable;
        message = "my.protonVpn uses the iptables firewall backend; do not enable networking.nftables on the same host.";
      }
      {
        # The owner is configured per host rather than defaulted here, so a
        # typo or an assumed username fails at evaluation instead of leaving a
        # download directory owned by an account that does not exist.
        assertion = builtins.hasAttr cfg.downloadOwner config.users.users;
        message = "my.protonVpn.downloadOwner = \"${cfg.downloadOwner}\" does not name an existing user on this host.";
      }
    ];
  };
}
