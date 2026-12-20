_: {
  users.users.vector = {
    isSystemUser = true;
    group = "vector";
    extraGroups = ["systemd-journal"];
  };
  users.groups.vector = {};

  services.vector = {
    enable = true;
    validateConfig = true;
    journaldAccess = true;

    settings = {
      sources.journald = {
        type = "journald";
      };

      sources.vector_logs = {
        type = "internal_logs";
      };

      transforms = {
        error_filter = {
          type = "filter";
          inputs = ["journald" "vector_logs"];
          condition = ''
            if exists(.priority) {
              # Try to cast to int. If it fails, default to 0 (Emergency) so it passes the <= 5 check.
              p = to_int(.priority) ?? 0
              p <= 5
            } else {
              # If the priority field is completely missing, send the log to be safe.
              true
            }
          '';
        };

        rate_limit = {
          type = "throttle";
          inputs = ["error_filter"];
          window_secs = 3456;
          threshold = 10;
        };
      };

      sinks.local_debug = {
        type = "console";
        inputs = ["rate_limit"];
        encoding = {
          codec = "text";
        };
      };
    };
  };
}
