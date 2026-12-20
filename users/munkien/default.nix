{
  config,
  pkgs,
  lib,
  ...
}: {
  age.secrets."munkien_password_hashed" = {
    rekeyFile = ./password.age;
  };

  services.jotta-cli.enable = true;
  programs.fish.enable = true;

  my.user = {
    developer.enable = true;
    # Nothing starts automatically at login: codium, spotify, discord and
    # steam are launched from the top panel's quick launch widget instead, so
    # they no longer use RAM from boot. lutris and heroic are started by hand
    # for the same reason (see the 2026-12-13 freeze).
    autostart = lib.mkIf config.my.desktop.enable [];
  };

  users.users.munkien = {
    isNormalUser = true;
    hashedPasswordFile = config.age.secrets.munkien_password_hashed.path;
    description = "Anders";
    extraGroups = ["networkmanager" "wheel" "podman" "docker" "kvm"];
    shell = pkgs.fish;
    openssh.authorizedKeys.keys = [(lib.strings.trim (builtins.readFile ./userkey.pub))];
  };

  home-manager.users.munkien.imports = [./home.nix];
}
