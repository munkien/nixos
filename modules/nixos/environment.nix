{lib, ...}: {
  # Fleet default; server-home-1 overrides it and asks for the password.
  security.sudo.wheelNeedsPassword = lib.mkDefault false;
  programs.git.enable = true;
  programs.fuse.userAllowOther = true;

  environment = {
    pathsToLink = [
      "/share/applications"
      "/share/xdg-desktop-portal"
    ];
  };
}
