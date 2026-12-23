{config, ...}: {
  # Bagland's CI jobs on this machine when it helps: `sudo ci-runner on`.
  # modules/nixos/ci-runner.nix says how a job is kept away from the host.
  my.ciRunner = {
    enable = true;
    organization = "Midtfyns-Festival";
    group = "lokal";
    # mf-azure is what the workflows ask for; mf-local picks this machine only.
    labels = ["self-hosted" "linux" "x64" "mf-azure" "mf-local"];
    tokenFile = config.age.secrets.github-runner-token.path;
    stateDir = "/scratch/ci-runner";

    # 16 of 32 GB: the rest is for the desktop, which has frozen on full RAM before.
    count = 2;
    cores = 6;
    memoryMiB = 8192;

    dockerImages = [
      "mcr.microsoft.com/cosmosdb/linux/azure-cosmos-emulator:vnext-latest"
      "mcr.microsoft.com/azure-storage/azurite"
    ];
  };

  age.secrets.github-runner-token = {
    rekeyFile = ../../secrets/services/github-runner-token.age;
    mode = "0400";
  };
}
