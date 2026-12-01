{lib, ...}: {
  # Home Assistant's declarative surface.
  #
  # Modelled on ./frigate/config.nix: settings are attrsets that get typed by
  # Nix and rendered to YAML, rather than a hand-written YAML string where a
  # misspelled key is invisible until HA starts.
  #
  # Scope is deliberately narrow. Only `template:` lives here. Everything else
  # (integrations, helpers created in the UI, lovelace) is still `.storage`,
  # written by HA itself, and is NOT declared -- see the module's preservation
  # rule for why that state is at least preserved across reboots.
  #
  # The VP (varmepumpe) optimization score is the reason this file exists: the
  # helpers were first built through the UI, which put them in `.storage` where
  # a rebuild from a clean config would not reproduce them.
  options.my.hassTemplateSensors = lib.mkOption {
    type = lib.types.attrs;
    default = {};
    description = ''
      Home Assistant `template:` YAML, as attrsets. Rendered to
      configuration.yaml by homeassistant.nix.
    '';
  };

  config.my.hassTemplateSensors = let
    # Entity ids of the statistics sensors created alongside these templates.
    # The statistics integration computes the 24h window; templates only do
    # arithmetic on its output. Splitting it this way is what keeps these
    # templates pure -- a template cannot read recorder history.
    starts24h = "sensor.heating_ebusd_hmu_vp_compressor_starts_24h";
    hours24h = "sensor.heating_ebusd_hmu_vp_compressor_hours_24h";
    # Mean depth below the integral threshold over the window, from the
    # statistics helper. 0 means the pump never fell behind; larger means it
    # spent time (and depth) in deficit.
    #
    # The entity_id carries no `heating_ebusd_hmu_` prefix, unlike the three
    # helpers above: those are statistics over *ebusd* entities and inherit
    # that device's name, while this one measures the template sensor below,
    # which belongs to no ebusd device.
    deficitMean = "sensor.vp_integral_deficit_mean_24h";
    integral = "sensor.heating_ebusd_hmu_energyintegral";

    # EnergyIntegral deficit threshold, °min. EnergyIntegral is negative when
    # the pump falls behind demand. -9.0 is 1.2 x I_start, with I_start taken
    # as -7.5: the midpoint of the range observed on this installation
    # (-25 .. +9) before the score existed. If Vaillant's commissioning value
    # for I_start is known, change it here rather than in the templates.
    # Kept as a string: `toString` on a float yields -9.000000, which is valid
    # Jinja but reads as noise in the rendered template, and HA's template
    # editor shows the raw text.
    integralThreshold = "-9.0";

    # Weights. The brief specified 0.35 runtime / 0.30 starts / 0.20
    # modulation / 0.15 integral. Modulation was dropped: this installation
    # has no compressor modulation signal anywhere in its ebusd hmu CSV (59
    # messages, none of them a modulation degree), and the pump runs on/off at
    # a single load -- 0.1 kW standby or 1.2-1.9 kW running, with no points in
    # between. A modulation score would have measured something the hardware
    # does not do. The 0.20 was redistributed over the three factors that are
    # actually measurable, in proportion to their original weights.
    # Strings, not floats: `toString` on a float renders 0.437500, which is
    # valid Jinja but noise in the template editor's source view.
    wRuntime = "0.4375"; # 0.35 / 0.80
    wStarts = "0.375"; # 0.30 / 0.80
    wIntegral = "0.1875"; # 0.15 / 0.80

    # Score curves, from the same brief.
    #   runtime:  <= 10 min/cycle = 0 pt, >= 60 min/cycle = 100 pt
    #   starts:   <=  6 starts/day = 100 pt, >= 36 starts/day = 0 pt
    #   integral: mean deficit depth 0 °min = 100 pt, >= 20 °min = 0 pt
    #
    # The brief scored integral as "% of the last 24 h spent below
    # 1.2 x I_start". That needs a per-sample time series, which templates
    # cannot read and the recorder only keeps on state change -- see the
    # deficit sensor below. Mean depth below the threshold is the same
    # information without the sampling assumption: a pump that dips slightly
    # for an hour and one that sits far under for a few minutes both show up,
    # and 0 exactly when healthy. 20 °min is the full-loss point: this
    # installation reached -63 °min overnight, so 20 is roughly where a
    # sustained deficit starts driving the house cold.
    scoreRuntime = ''
      {% set rt = states("sensor.vp_avg_runtime_24h") | float(0) %}
      {{ ((rt - 10) / 50 * 100) | clamp(0, 100) | round(1) }}'';
    scoreStarts = ''
      {% set s = states("${starts24h}") | float(0) %}
      {{ ((36 - s) / 30 * 100) | clamp(0, 100) | round(1) }}'';
    scoreIntegral = ''
      {% set d = states("${deficitMean}") | float(0) %}
      {{ (100 - (d / 20 * 100)) | clamp(0, 100) | round(1) }}'';
  in {
    template = [
      {
        sensor = [
          # Average compressor run length per cycle. Compressor hours and
          # starts are both cumulative totals, so their 24h *changes* are the
          # numerator and denominator; dividing hours by starts is the cycle
          # length directly, with no need to detect cycles.
          {
            name = "VP Avg Runtime 24h";
            unique_id = "vp_avg_runtime_24h";
            unit_of_measurement = "min";
            device_class = "duration";
            state_class = "measurement";
            state = ''
              {% set hrs = states("${hours24h}") | float(0) %}
              {% set starts = states("${starts24h}") | float(0) %}
              {% if starts > 0 %}{{ (hrs * 60 / starts) | round(1) }}{% else %}{{ 0 }}{% endif %}'';
          }

          {
            name = "VP Score Kjorsel";
            unique_id = "vp_score_kjorsel";
            unit_of_measurement = "pt";
            state_class = "measurement";
            state = scoreRuntime;
          }
          {
            name = "VP Score Starter";
            unique_id = "vp_score_starter";
            unit_of_measurement = "pt";
            state_class = "measurement";
            state = scoreStarts;
          }
          {
            name = "VP Score Integral";
            unique_id = "vp_score_integral";
            unit_of_measurement = "pt";
            state_class = "measurement";
            state = scoreIntegral;
          }

          {
            name = "VP Optimization Score";
            unique_id = "vp_optimization_score";
            unit_of_measurement = "%";
            state_class = "measurement";
            icon = "mdi:heat-pump";
            # Components are recomputed here rather than read from the three
            # sensors above, so the headline number cannot disagree with what
            # the dashboard shows if one of them goes unavailable mid-render.
            state = ''
              {% set rt = states("sensor.vp_avg_runtime_24h") | float(0) %}
              {% set starts = states("${starts24h}") | float(0) %}
              {% set d = states("${deficitMean}") | float(0) %}
              {% set s_run = ((rt - 10) / 50 * 100) | clamp(0, 100) %}
              {% set s_start = ((36 - starts) / 30 * 100) | clamp(0, 100) %}
              {% set s_int = (100 - (d / 20 * 100)) | clamp(0, 100) %}
              {{ (${wRuntime} * s_run + ${wStarts} * s_start + ${wIntegral} * s_int) | round(1) }}'';
          }

          # The deficit is a NUMBER, not a binary_sensor, and that is
          # deliberate.
          #
          # The first version made this a binary_sensor and derived "% of time
          # under the threshold" from statistics' count_on / count. That does
          # not work: the recorder stores a row only when an entity's *state*
          # changes, and this flag sat `off` for its whole life, so
          # count_on/count was 0/1 forever -- a score that always read 100 pt
          # regardless of the pump. A fraction of samples can only measure a
          # fraction of time if samples accumulate over time, which needs a
          # value that keeps changing.
          #
          # Emitting the depth below the threshold (0 when above) makes most
          # renders a new number, so the recorder keeps a row per update and
          # statistics' mean over the window is meaningful.
          {
            name = "VP Integral Deficit";
            unique_id = "vp_integral_deficit";
            unit_of_measurement = "°min";
            state_class = "measurement";
            icon = "mdi:thermometer-alert";
            state = ''
              {% set i = states("${integral}") | float(0) %}
              {% set limit = ${integralThreshold} | float(0) %}
              {{ (limit - i) | round(2) if i < limit else 0 }}'';
          }
        ];
      }
    ];
  };
}
