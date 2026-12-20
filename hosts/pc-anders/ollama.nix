{
  pkgs,
  lib,
  ...
}: {
  systemd.tmpfiles.rules = [
    "d /persist/ollama 0777 root root -"
    "d /persist/ollama/models 0775 ollama ollama -"
    # Models live on /persist and must belong to the static ollama user. Files
    # created under an older UID mapping (now nscd) made ollama.service fail
    # with permission denied on manifests/ and every switch exit with status 4.
    "Z /persist/ollama/models - ollama ollama -"
  ];

  services.ollama = {
    enable = true;
    user = "ollama";
    group = "ollama";

    package = pkgs.ollama-rocm;
    openFirewall = true;

    modelsDir = "/persist/ollama/models";

    # On an iGPU the model and its KV cache share system RAM with everything
    # else: never keep more than one model resident, serve one request at a
    # time, and unload the model after five idle minutes.
    environmentVariables = {
      OLLAMA_MAX_LOADED_MODELS = "1";
      OLLAMA_NUM_PARALLEL = "1";
      OLLAMA_KEEP_ALIVE = "5m";
    };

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
