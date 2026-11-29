{
  # Shared Podman networks for the home-infra containers.
  #
  # `internal_net` used to be declared by arion as
  # `virtualisation.arion.projects.home-infra.settings.networks.internal_net`.
  # Quadlet declares networks as first-class objects, so it lives here instead
  # of inside whichever service happened to need it first. Declaring it twice
  # is an evaluation error, so it gets exactly one home.
  #
  # Only frigate is on this network. It is kept because frigate's config may
  # reference it by name; a service with `network_mode = "host"` (homeassistant,
  # omada, matterjs-server) never joins it.
  virtualisation.quadlet.networks.internal_net = {};
}
