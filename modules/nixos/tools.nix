{
  pkgs,
  lib,
  config,
  ...
}: {
  environment.systemPackages = with pkgs;
    [
      wget
      rustscan
      btop
      fastfetch
      ncdu
      trippy
      pwgen
      gping
      trashy
      usbutils
      bcachefs-tools
      just
      e2fsprogs # chattr command
      jq
    ]
    # Desktop notification helpers; nothing on a headless host can show them.
    ++ lib.optionals config.my.desktop.enable [
      libnotify
      kdePackages.kdialog
    ];
}
