{
  pkgs,
  lib,
  ...
}: {
  systemd.tmpfiles.rules = [
    "d /persist/ollama 0777 root root -"
  ];

  services.ollama = {
    enable = true;
    user = "ollama";
    group = "ollama";

    package = pkgs.ollama-rocm;
    openFirewall = true;

    modelsDir = "/persist/ollama/models";

    loadModels = [
      "llama3"
      #"gemma3"
      #"deepseek-r1:latest"
    ];
  };

  # Upstream defines ollama-model-loader with Type = "exec" and no
  # RemainAfterExit, but the script exits once the pulls finish. systemd then
  # reports the unit as failed ("the following units failed") even though the
  # last run exited 0, which makes every switch return non-zero.
  # Recording success keeps the unit from being reported as failed; Restart
  # stays disabled because this is a one-shot load, not a daemon.
  systemd.services.ollama-model-loader.serviceConfig = {
    Type = lib.mkForce "oneshot";
    RemainAfterExit = true;
    Restart = lib.mkForce "no";
  };

  # systemd.services.ollama.serviceConfig = {
  #   ReadWritePaths = [ "/persist/ollama/models" ];
  # };

  # systemd.services.ollama-model-loader.serviceConfig = {
  #   ReadWritePaths = [ "/persist/ollama/models" ];
  # };
}
