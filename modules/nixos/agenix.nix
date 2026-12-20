{
  config,
  inputs,
  pkgs,
  ...
}: {
  imports = [
    inputs.agenix.nixosModules.default
    inputs.agenix-rekey.nixosModules.default
  ];

  age.rekey = {
    masterIdentities = ["~/.ssh/id_ed25519"];
    storageMode = "local";
    localStorageDir = ../../hosts/${config.networking.hostName}/secrets;
  };

  environment.systemPackages = with pkgs; [
    inputs.agenix.packages.${stdenv.hostPlatform.system}.default
    ssh-to-age
    mkpasswd
  ];

  fileSystems."/persist".neededForBoot = true;

  age.identityPaths = [
    "/persist/etc/ssh/ssh_host_ed25519_key"
  ];

  # SSH host keys (including the ed25519 identity used above) are declared in
  # modules/nixos/ssh.nix. Do not add another hostKeys list here: NixOS
  # concatenates the lists, which duplicates keys in sshd's config.
}
