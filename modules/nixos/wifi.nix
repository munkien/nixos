{pkgs, ...}: {
  networking = {
    wireless.enable = false;
    networkmanager = {
      enable = true;
      dhcp = "internal";
      wifi = {
        backend = "iwd";
        powersave = false;
      };

      # With the iwd backend, NetworkManager delegates autoconnect to iwd by
      # default (wifi.iwd.autoconnect=true). iwd only knows networks stored in
      # /var/lib/iwd, which is not preserved on this tmpfs-root host, so the
      # declarative NM profiles never autoconnect at boot. Let NM initiate
      # autoconnect using those profiles instead.
      settings.device."wifi.iwd.autoconnect" = false;
    };
  };

  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="net", KERNEL=="wl*", RUN+="${pkgs.iw}/bin/iw dev %k set power_save off"
  '';
  boot.extraModprobeConfig = ''
    options iwlwifi power_save=0
    options iwlmvm power_scheme=1
  '';

  networking.wireless.iwd.settings = {
    Roam = {
      RoamRetryInterval = 15;
      RoamThreshold = -75;
    };
  };
}
