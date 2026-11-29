_: {
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    # The legacy `publish.{enable,addresses,workstation}` options are obsolete;
    # they are expressed directly as daemon settings.
    settings.publish = {
      "disable-publishing" = false;
      "publish-addresses" = true;
      "publish-workstation" = true;
    };
  };
}
