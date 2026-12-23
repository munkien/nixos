{pkgs, ...}: {
  time.timeZone = "Europe/Copenhagen";
  console.keyMap = "dk-latin1";

  i18n = {
    defaultLocale = "en_GB.UTF-8";
    extraLocales = ["da_DK.UTF-8/UTF-8" "en_DK.UTF-8/UTF-8"];
    extraLocaleSettings = {
      LC_ADDRESS = "da_DK.UTF-8";
      LC_IDENTIFICATION = "da_DK.UTF-8";
      LC_MEASUREMENT = "da_DK.UTF-8";
      LC_MONETARY = "da_DK.UTF-8";
      LC_NAME = "da_DK.UTF-8";
      LC_NUMERIC = "da_DK.UTF-8";
      LC_PAPER = "da_DK.UTF-8";
      LC_TELEPHONE = "da_DK.UTF-8";
      LC_TIME = "da_DK.UTF-8";
    };
  };

  services.timesyncd.enable = false;
  # The nixpkgs module already writes `makestep` and `driftfile` and uses the
  # nixos.pool.ntp.org servers; the extraConfig that used to be here repeated
  # both directives with different values and added a second pool. UDP 123 was
  # also open in the firewall, but chrony is a client here (no `allow`), so
  # nothing was listening for it.
  services.chrony.enable = true;

  # Drift file and saved RTC state; without it chrony re-learns the clock's
  # drift from scratch after every boot.
  preservation.preserveAt."/persist".directories = [
    {
      directory = "/var/lib/chrony";
      user = "chrony";
      group = "chrony";
      mode = "0750";
    }
  ];

  fonts = {
    enableDefaultPackages = true;
    packages = with pkgs; [
      noto-fonts
      noto-fonts-cjk-sans
      noto-fonts-color-emoji
      fira-code
      fira-code-symbols
      nerd-fonts.fira-code
    ];

    # Optional: Set the absolute fallback fonts if a specific app ignores KDE's rules
    fontconfig.defaultFonts = {
      serif = ["Noto Serif"];
      sansSerif = ["Noto Sans"];
      monospace = ["FiraCode Nerd Font"];
    };
  };
}
