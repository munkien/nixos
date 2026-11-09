{
  lib,
  config,
  inputs,
  ...
}: {
  imports = [
    inputs.comin.nixosModules.comin
  ];

  preservation = {
    preserveAt."/persist" = {
      directories = [
        "/persist/comin"
      ];
    };
  };

  services.comin = {
    enable = lib.mkDefault false;
    desktop = {
      enable = config.my.desktop.enable;
      title = "Comin Auto-update";
    };
    remotes = [
      {
        name = "origin";
        url = "https://github.com/munkien/nixos.git";
        branches.main.name = "main";
      }
    ];
  };

  # comin clones this repo over HTTPS. The repo is public, so no credentials are
  # needed for read access — but git still runs its authentication flow when it
  # cannot find stored credentials, and with no terminal attached it falls back
  # to reading /dev/console. On a headless host that blocks the boot until
  # someone presses Enter, which is how this was first noticed.
  #
  # It interacts badly with the health gate: `fleet-health-check` requires
  # comin.service to be active, so a comin blocked on a prompt keeps the gate
  # from passing, boot-complete.target is never reached, and the generation is
  # never blessed — the boot counter keeps running down.
  #
  # GIT_TERMINAL_PROMPT=0 makes git fail immediately rather than prompt, and
  # GIT_ASKPASS=/bin/true answers any prompt that still reaches it with an empty
  # string. A credentials problem then becomes a recoverable comin failure
  # (Restart = "always" retries) instead of a boot that waits for a keypress.
  systemd.services.comin.environment = {
    GIT_TERMINAL_PROMPT = "0";
    GIT_ASKPASS = "/bin/true";
  };
}
