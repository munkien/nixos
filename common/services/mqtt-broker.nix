# How a service on this host finds the MQTT broker.
#
# A plain helper rather than a module, like quadlet-defaults.nix: every MQTT
# client imports it and reads the broker's port from the host's
# `my.services.mosquitto` declaration instead of repeating 1883 as a literal
# (ADR-0002, decision 4). The broker module reads the same value for its
# listener, so the port is written once, in the host file.
#
# A client on a host that declares no broker fails evaluation with a message
# naming the client, instead of silently pointing at a dead port.
{config}: let
  broker = config.my.services.mosquitto or null;
in {
  # null when no broker is declared; `assertionFor` then stops the build
  # before the value can reach a running service.
  port =
    if broker == null
    then null
    else broker.localPort;

  # The broker as seen from a bridged container, where loopback is the
  # container itself: the host's own LAN name. Host-network and native
  # clients use loopback instead.
  hostFromContainer = "${config.networking.hostName}.home.arpa";

  assertionFor = client: {
    assertion = broker != null && broker.localPort != null;
    message = ''
      ${client} needs the MQTT broker, but my.services.mosquitto declares no
      port on this host. Declare it (e.g. my.services.mosquitto.ports = [1883])
      on the host that imports common/services/mosquitto.nix.
    '';
  };
}
