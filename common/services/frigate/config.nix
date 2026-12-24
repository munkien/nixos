{
  config,
  lib,
  ...
}: let
  broker = import ../mqtt-broker.nix {inherit config;};

  # Camera defaults, so the three cameras do not repeat the same four settings.
  #
  # detect resolution is 1280x720, not the 1920x1080 these cameras capture.
  # Detection runs on the CPU here (the cpu detector, ~20-25 ms/frame for the
  # three cameras together) and inference cost scales with pixels, so full-HD
  # detection was spending roughly 2.25x the CPU for no accuracy gain at these
  # object sizes -- frigate's own guidance is 720p for detection. Recording and
  # snapshots are unaffected: they use the stream at full resolution, and
  # `detect` is a separate post-decode scale.
  cameraDefaults = {
    detect = {
      width = 1280;
      height = 720;
      fps = 5;
    };
    objects.track = ["person" "car" "dog"];
  };

  # Merge a camera's own settings over the defaults. Recursive, so setting only
  # `detect.fps` keeps the default width, height and fps.
  camera = settings: lib.recursiveUpdate cameraDefaults settings;

  # RTSP paths come from an age-encrypted env_file at runtime, so they cannot be
  # known to Nix. Frigate substitutes these itself, which is why they keep
  # single braces rather than Nix interpolation.
  secret = name: "{${name}}";

  drivewayUrl =
    "rtsp://{FRIGATE_DRIVEWAY_USER}:{FRIGATE_DRIVEWAY_PASS}"
    + "@{FRIGATE_DRIVEWAY_IP}:554/live/ch00_0";
in {
  options.my.frigateSettings = lib.mkOption {
    type = lib.types.attrs;
    description = "Frigate settings as attrsets; rendered to config.yml by frigate.nix.";
  };

  # Rendered to frigate's config.yml by the service module.
  config.assertions = [(broker.assertionFor "frigate")];

  config.my.frigateSettings = {
    mqtt = {
      enabled = true;
      # Frigate runs in a bridged container, where loopback is the container
      # itself, so it reaches the broker through the host's own LAN name.
      host = "${config.networking.hostName}.home.arpa";
      inherit (broker) port;
      client_id = "frigate";
      user = "{FRIGATE_MQTT_USER}";
      password = "{FRIGATE_MQTT_PASSWORD}";
    };

    ffmpeg.hwaccel_args = "preset-vaapi";

    # Restreamed via go2rtc. Declaring streams here is what makes a live view
    # available over WebRTC (sub-second) instead of the HLS fallback that HA
    # uses when no restream exists.
    #
    # NOTE: `go2rtc:` is an untyped pass-through in frigate's config model
    # (RestreamConfig, `extra="allow"`), so frigate's EnvString substitution --
    # which only applies to `ffmpeg.inputs[].path` -- does NOT process these.
    # The single-brace placeholders are expanded by go2rtc itself. Verified:
    # /dev/shm/go2rtc.yaml shows the resolved URL, and /api reports
    # rtsp.listen :8554.
    #
    # The URL MUST stay quoted. Frigate writes this block in YAML *flow* style,
    # and attic1's URL contains &, ? and = -- flow-syntax metacharacters. Left
    # raw, go2rtc rejects the whole config:
    #
    #   WRN error="yaml: did not find expected ',' or '}'"
    #
    # and silently falls back to defaults, so no stream is served over
    # rtsp://127.0.0.1:8554/attic1. Reproduced and confirmed fixed by running
    # go2rtc against the generated file with and without the quotes.
    #
    # All three cameras get a restream. Without an entry a camera has no
    # go2rtc stream at all, so HA falls back to Frigate's HLS for live views --
    # slow to first frame and more CPU, which is the opposite of what the CPU
    # detector needs. Only attic1 was declared originally.
    #
    # driveway's URL is assembled from the three parts the env file already
    # provides, because it never had a single-path variable.
    go2rtc.streams = {
      attic1 = "\"${secret "FRIGATE_ATTIC1_PATH"}\"";
      driveway = "\"rtsp://{FRIGATE_DRIVEWAY_USER}:{FRIGATE_DRIVEWAY_PASS}@{FRIGATE_DRIVEWAY_IP}:554/live/ch00_0\"";
      garage = "\"${secret "FRIGATE_GARAGE_PATH"}\"";
    };

    detect.enabled = true;
    snapshots.enabled = true;

    record = {
      enabled = true;

      # Frigate keeps a recording if ANY retain rule matches, so a low
      # continuous window plus longer alert retention is additive rather than
      # exclusive.
      #
      # Continuous is the expensive part: three cameras at 1080p/5fps produce
      # roughly 19 GB/day (~485 GB over five months, measured on /media). Two
      # days is enough to catch "what happened last night" without carrying a
      # month of unwatched footage.
      continuous.days = 2;

      alerts.retain = {
        # 365, not 730. At the observed rate a full two years of alerts does not
        # fit: /persist media has ~649 GB free, and 730 days of motion-gated
        # alerts would likely exhaust it, at which point frigate stops recording
        # entirely. 365 is a deliberate ceiling to revisit once a week of real
        # growth has been measured.
        days = 365;
        mode = "motion";
      };
      detections.retain = {
        days = 14;
        mode = "motion";
      };
    };

    cameras = {
      driveway = camera {
        ffmpeg.inputs = [
          {
            path = drivewayUrl;
            roles = ["record" "detect"];
          }
        ];
        zones.actual_driveway = {
          coordinates = "0.043,0.383,0.696,0.584,0.702,0.721,0.853,0.736,0.898,0.658,0.947,0.65,0.926,0.998,0.006,0.997,0.005,0.418";
          loitering_time = 0;
          friendly_name = "Actual Driveway";
        };
        review.alerts.required_zones = "actual_driveway";
      };

      garage = camera {
        ffmpeg.inputs = [
          {
            path = secret "FRIGATE_GARAGE_PATH";
            roles = ["record" "detect"];
          }
        ];
      };

      attic1 = camera {
        ffmpeg.inputs = [
          {
            path = secret "FRIGATE_ATTIC1_PATH";
            roles = ["record" "detect"];
          }
        ];
        objects = {
          # `mouse` is the only rodent class COCO has; there is no `rat`.
          # A rat in this attic has been observed classified as `cat`, which is
          # the usual COCO failure on a small warm blob at distance -- it has no
          # close rodent class at that scale, so the detector picks the nearest
          # shape. Both are tracked, because catching it as `cat` is still an
          # event; the label is just wrong.
          track = ["bird" "cat" "mouse"];

          filters = {
            # Defaults are threshold 0.7 / min_score 0.5. A rat or mouse fills
            # very few pixels at attic distance and inference rarely clears 50%
            # on it, so detections were discarded before tracking -- this camera
            # has produced no events at all. Lowered so small objects survive;
            # raised area floors are left alone (min_area already defaults to 0).
            cat = {
              threshold = 0.5;
              min_score = 0.3;
            };
            mouse = {
              threshold = 0.45;
              min_score = 0.25;
            };
          };
        };
      };
    };
  };
}
