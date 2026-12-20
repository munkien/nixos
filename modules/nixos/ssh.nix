_: {
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
      PubkeyAuthentication = true;
    };
    # This is the single source of truth for host keys. NixOS concatenates
    # `hostKeys` lists across modules, so declaring a path in two modules
    # advertises the same key twice and the client warns:
    #   client_input_hostkeys: received duplicated ... host key
    hostKeys = [
      {
        path = "/persist/etc/ssh/ssh_host_rsa_key";
        type = "rsa";
        bits = 4096;
      }
      {
        path = "/persist/etc/ssh/ssh_host_ed25519_key";
        type = "ed25519";
      }
    ];
  };

  # System-wide SSH client configuration
  programs.ssh = {
    # startAgent is intentionally NOT set: home-manager's services.ssh-agent
    # owns the single agent at /run/user/1000/ssh-agent. Having both let a
    # display manager's session-startup agent race the systemd one for
    # SSH_AUTH_SOCK, so a key added to one was invisible to the other.
    extraConfig = ''
      ServerAliveInterval 60
      ServerAliveCountMax 3

      # Automation Identity
      Match User root Host github.com
        User git
        IdentityFile /persist/etc/ssh/ssh_host_ed25519_key
        IdentitiesOnly yes
    '';
    knownHosts."github.com".publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
  };

  # Enable Mosh for high-latency/mobile links
  programs.mosh.enable = true;
  networking.firewall.allowedUDPPortRanges = [
    {
      from = 60000;
      to = 61000;
    }
  ];
}
