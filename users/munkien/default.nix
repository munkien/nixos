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
    autostart = lib.mkIf config.my.desktop.enable [
      "spotify"
      "vscodium"
      "discord"
      "steam"
      # lutris and heroic are started by hand: autostarting yet more
      # Electron/CEF apps added to the memory pressure behind the
      # 2026-12-13 freeze.
    ];
  };

  users.users.munkien = {
    isNormalUser = true;
    hashedPasswordFile = config.age.secrets.munkien_password_hashed.path;
    description = "Anders";
    extraGroups = ["networkmanager" "wheel" "podman" "docker" "kvm"];
    shell = pkgs.fish;
    openssh.authorizedKeys.keys = [(lib.strings.trim (builtins.readFile ./userkey.pub))];
  };

  preservation.preserveAt."/persist" = {
    directories = [
      {
        directory = "/home/munkien/nixos";
        user = "munkien";
        group = "users";
      }
      {
        directory = "/home/munkien/.ssh";
        user = "munkien";
        group = "users";
        mode = "0700";
      }
    ];
  };

  home-manager.users.munkien.imports = [./home.nix];
}
