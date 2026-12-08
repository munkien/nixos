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

  options.my.hassShellCommands = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    default = {};
    description = ''
      Home Assistant `shell_command:` entries (name -> command). Rendered to
      configuration.yaml by homeassistant.nix alongside `template:`.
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

        # The thermostat Smart Heating Control drives.
        #
        # This replaced an equivalent MQTT-discovery climate. Both read and
        # write the same ebusd topics, but MQTT can only subscribe to topics,
        # and the room temperature we want comes from the ventilation unit --
        # an entity of the Dantherm integration, not an MQTT one. A template
        # climate can read any entity in the instance, so the two sources
        # (ebusd for setpoint/mode, Dantherm for room temperature) finally live
        # in one entity instead of needing a bridge publisher in between.
        climate = [
          {
            name = "Heat Pump Z1";
            unique_id = "ebusd_720_z1_thermostat";

            # Room temperature from the ventilation unit's extract duct: the
            # air pulled out of the house, which is what the rooms actually
            # are. It reads ~1.5 °C warmer than the 720's own sensor
            # (23.5 vs 22.0), because the extract duct also carries bathroom
            # and kitchen air. That bias is chosen deliberately: it makes SHC
            # heat slightly less, and the 720 controller's sensor sits in the
            # controller, not in a room.
            current_temperature = ''
              {{ states("sensor.ventilation_unit_extract_temperature") | float(0) }}'';

            # The 720 reports the active setpoint here. Reading it from the
            # ebusd sensor rather than tracking what we last sent keeps the
            # entity honest when the pump's own schedule moves it.
            target_temperature = ''
              {{ states("sensor.heating_ebusd_720_z1actualroomtempdesired") | float(20) }}'';

            # ebusd reports z1OpMode as off/auto/day/night. 'day' and 'night'
            # are both "heat" to HA; the schedule distinction is the 720's.
            # Every op-mode except "off" is heat. Mapping day/night/auto to
            # their own names instead put the entity outside its own
            # `hvac_modes`: when the 720's schedule switched it to "auto" on
            # 2026-12-02 the template reported "auto", HA rejected it
            #   Received invalid climate hvac_mode: auto for entity
            #   climate.heat_pump_z1, expected one of off, heat
            # and the entity sat `unknown` while still polling. The schedule
            # distinction is the 720's, not HA's -- set_hvac_mode below still
            # sends "auto"/"off", so the pump is driven exactly as before.
            hvac_mode = ''
              {{ "off" if states("sensor.heating_ebusd_720_z1opmode") == "off"
                 else "heat" }}'';
            hvac_modes = "{{ ['off', 'heat'] }}";

            min_temperature = 15;
            max_temperature = 25;
            precision = 0.5;
            temperature_unit = "°C";

            set_temperature = [
              {
                action = "mqtt.publish";
                data = {
                  topic = "ebusd/720/Z1ActualRoomTempDesired/set";
                  payload = "{{ temperature }}";
                };
              }
            ];
            set_hvac_mode = [
              {
                action = "mqtt.publish";
                data = {
                  topic = "ebusd/720/Z1OpMode/set";
                  payload = "{{ 'off' if hvac_mode == 'off' else 'auto' }}";
                };
              }
            ];
          }
        ];
      }
    ];
  };

  # Push a room temperature into the VRC 720 as if it came from a VR 92 remote.
  #
  # Background, because none of this is guessable from the frame alone:
  # ebusd runs as master 30 (paired with slave 35, Vaillant's Remote 1) and
  # answers the 720's identification request for a `VR_92`, see
  # services/ebusd.nix. Once the 720's zone 1 is assigned to Remote 1
  # (`Z1RoomZoneMapping = VR91_1` in ebusd's CSV wording -- the VR 92 reports
  # the same label) it regulates on the temperature register below rather than
  # on its own internal sensor.
  #
  # The frame. `15` destination (the 720), `b5 24` command, `0a` frame length,
  # then `06 01` opcode, `0a` group, `01` remote instance (Remote 1),
  # `0f 00` register, `04` payload length, and finally the temperature as a
  # 32-bit little-endian IEEE-754 float. ACK is `02 00 0a`.
  #
  # Deliberately NOT `ebusd/global/hex`: no such MQTT command topic exists.
  # mqtthandler.cpp only accepts a final topic segment of `set`, `get` or
  # `list`, and silently drops anything else, so an automation publishing
  # there would do nothing and report no error. Neither does ebusd expose a
  # writable message definition for register 0f, so `.../set` cannot reach it
  # either. The only two routes are the `ebusctl hex` command and the raw
  # command port, so this shells out to the port over nc from inside the
  # container: ebusd publishes on the host netns so 127.0.0.1:8888 is
  # reachable, and the HA image has no ebusctl.
  #
  # A shell_command has to be declared somewhere HA reads at startup. It cannot
  # live in automations.yaml (a shell_command is a top-level key, not an
  # automation), and configuration.yaml is generated here, so it is declared
  # as an option and rendered by homeassistant.nix like `template:` already is.
  config.my.hassShellCommands = {
    vaillant_push_room_temp = let
      # jinja -> 32-bit LE IEEE-754 hex. HA templates have no struct.pack, so
      # the bits are assembled by hand: sign, 8-bit biased exponent, 23-bit
      # mantissa.
      #
      # `floor` is a *function* in HA's Jinja environment, not a filter --
      # `v | floor` fails at runtime with "No filter named 'floor' found", and
      # because shell_command renders its template lazily the failure only
      # shows up in the log when the automation runs, never at startup.
      #
      # The mantissa is rounded, not truncated: truncating loses the low bit
      # and reads up to 5e-7 low. Rounding can reach 2**23 on inputs just
      # under a power of two, which would overflow into the exponent, so that
      # one case is handled explicitly. Verified against struct.pack('<f', x)
      # for 18 inputs including the carry boundary (7.999999, 15.9999, ...).
      toHex = ''
        {%- set t = states('sensor.ventilation_unit_extract_temperature') | float(none) -%}
        {%- if t is none or t < -40 or t > 60 -%}
          {%- set bytes = 'unavailable' -%}
        {%- elif t == 0 -%}
          {%- set bytes = '00000000' -%}
        {%- else -%}
          {%- set sign = 1 if t < 0 else 0 -%}
          {%- set v = t | abs -%}
          {%- set e = floor(log(v, 2)) | int -%}
          {%- set m = (((v / (2.0 ** e)) - 1.0) * (2.0 ** 23)) | round | int -%}
          {%- if m >= (2 ** 23) -%}
            {%- set m = m - (2 ** 23) -%}
            {%- set e = e + 1 -%}
          {%- endif -%}
          {%- set bits = (sign * (2 ** 31)) + ((e + 127) * (2 ** 23)) + m -%}
          {%- set bytes = '%02x%02x%02x%02x' | format(
                bits % 256, (bits // 256) % 256,
                (bits // 65536) % 256, (bits // 16777216) % 256) -%}
        {%- endif -%}
        {{ bytes }}
      '';
    in ''
      b=$(echo "${toHex}")
      if [ "$b" = "unavailable" ]; then
        echo "vaillant_push_room_temp: no usable room temperature" >&2
        exit 1
      fi
      # nc exits 0 even when ebusd replies with an error, so the reply is
      # checked rather than the exit status: a successful write answers 02 00 0a.
      r=$(printf 'hex 15b5240a06010a010f00%s\n' "$b" | nc -w 3 127.0.0.1 8888)
      case "$r" in
        02000a*) exit 0 ;;
        *) echo "vaillant_push_room_temp: unexpected reply '$r' for $b" >&2; exit 1 ;;
      esac
    '';
  };
}
