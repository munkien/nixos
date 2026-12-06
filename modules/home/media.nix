{
  pkgs,
  lib,
  osConfig,
  ...
}:
lib.mkIf osConfig.my.desktop.enable {
  home.packages = with pkgs; [
    # Media & Socials
    # OpenASAR is required here, not cosmetic. Upstream discord resolves its
    # native modules as `discord_desktop_core-1` (built from installed.json) and
    # pushes that versioned path onto Module.globalPaths; nixpkgs ships only the
    # unversioned directory inside the read-only store, so nothing is found and
    # the app dies with "Error: Cannot find module 'discord_desktop_core'"
    # before any window appears. The versioned aliases cannot be created either,
    # because modules/ resolves into /nix/store, which is mounted ro.
    #
    # OpenASAR resolves the other way round: it pushes the bare modules dir onto
    # globalPaths, patches Module._resolveLookupPaths so it is consulted even
    # when a caller emptied `paths`, and installs modules as join(base, name)
    # with no version suffix -- exactly the nixpkgs layout. Verified: resolving
    # discord_desktop_core through that strategy returns
    # <store>/opt/Discord/modules/discord_desktop_core/index.js.
    (discord.override {withOpenASAR = true;})
    spotify
    vlc
    mpv

    # Torrent client. Its traffic is routed through proton0 and firewalled to
    # that interface only -- see modules/nixos/proton-vpn.nix. One manual step
    # remains after first launch: Preferences -> Advanced -> Network Interface
    # must be set to proton0. That setting lives in ~/.config/qBittorrent, which
    # is mutable state outside this configuration, so it cannot be declared
    # here. Leaving it on "Any" still works (the kernel uid rule and the
    # firewall both force proton0), but binding it makes the intent explicit and
    # fails the client closed if the tunnel is down.
    qbittorrent

    # Video editing
    kdePackages.kdenlive
    glaxnimate
    mediainfo
    ffmpeg-full
    #handbrake: Errors out 12-07-2026
  ];
}
