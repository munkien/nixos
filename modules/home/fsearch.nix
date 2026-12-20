{
  lib,
  osConfig,
  pkgs,
  config,
  ...
}:
lib.mkIf osConfig.my.desktop.enable {
  home.packages = [pkgs.fsearch];

  # FSearch 0.2.x config. The database index lives in ~/.local/share/fsearch/
  # and is built at login and refreshed by fsearch-index.timer, so searches work
  # immediately without opening the GUI first. Add more location_N blocks here
  # if another tree should be searchable.
  xdg.configFile."fsearch/fsearch.conf" = {
    force = true;
    text = ''
      [Database]
      update_database_on_launch=true
      update_database_every=false
      update_database_every_hours=0
      update_database_every_minutes=30
      exclude_hidden_files_and_folders=false
      follow_symbolic_links=false
      location_1=${config.home.homeDirectory}
      location_enabled_1=true
      location_update_1=true
      location_one_filesystem_1=false
      location_2=/persist/ImportantData
      location_enabled_2=true
      location_update_2=true
      location_one_filesystem_2=false
      location_3=/persist/services
      location_enabled_3=true
      location_update_3=true
      location_one_filesystem_3=false
      exclude_location_1=/proc
      exclude_location_enabled_1=true
      exclude_location_2=/sys
      exclude_location_enabled_2=true
      exclude_location_3=${config.home.homeDirectory}/.cache
      exclude_location_enabled_3=true
      exclude_location_4=${config.home.homeDirectory}/.nix-profile
      exclude_location_enabled_4=true
      exclude_location_5=${config.home.homeDirectory}/.local/state
      exclude_location_enabled_5=true
      exclude_location_6=${config.home.homeDirectory}/.cargo
      exclude_location_enabled_6=true
      # Large game/runtime/sync trees: scanning them bloats the index and
      # makes the login scan spike to several GB of RAM for no search value.
      exclude_location_7=${config.home.homeDirectory}/.local/share/Steam
      exclude_location_enabled_7=true
      exclude_location_8=${config.home.homeDirectory}/.local/share/Trash
      exclude_location_enabled_8=true
      exclude_location_9=${config.home.homeDirectory}/.local/share/flatpak
      exclude_location_enabled_9=true
      exclude_location_10=${config.home.homeDirectory}/.local/share/containers
      exclude_location_enabled_10=true
      exclude_location_11=${config.home.homeDirectory}/.local/share/umu
      exclude_location_enabled_11=true
      exclude_location_12=${config.home.homeDirectory}/.local/share/lutris
      exclude_location_enabled_12=true
      exclude_location_13=${config.home.homeDirectory}/.local/share/baloo
      exclude_location_enabled_13=true
      exclude_location_14=${config.home.homeDirectory}/jottasync
      exclude_location_enabled_14=true
      # 1.7 TB of old game installs, ~735k of ImportantData's ~800k files;
      # keeping it out makes the login scan an order of magnitude cheaper.
      exclude_location_15=/persist/ImportantData/ImportantData/Spil
      exclude_location_enabled_15=true
    '';
  };

  systemd.user.services.fsearch-index = {
    Unit.Description = "Update FSearch file index";
    Service = {
      Type = "oneshot";
      ExecStart = "${pkgs.fsearch}/bin/fsearch --update-database";
      Nice = 10;
      IOSchedulingClass = "idle";
    };
    Install.WantedBy = ["default.target"];
  };

  systemd.user.timers.fsearch-index = {
    Unit.Description = "Refresh FSearch file index every 30 minutes";
    Timer = {
      OnCalendar = "*:0/30";
      Persistent = true;
      Unit = "fsearch-index.service";
    };
    Install.WantedBy = ["timers.target"];
  };
}
