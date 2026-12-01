{
  inputs,
  username,
  ...
}:

{
  imports = [
    inputs.nixos-m4-mini.nixosModules.default
    ./disk-layout.nix
    ../../../nixos
  ];

  hardware = {
    m4mini.enable = true;
    # The Bluetooth keyboard types the LUKS passphrase.
    m4mini.initrdBluetooth.enable = true;
    logitech.mx-master-3s-for-mac.enable = true;
  };

  modules.desktop = {
    enable = true;
    inherit username;
  };

  # Announces the machine as stolen-bride.local on the local network.
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
    settings.publish = {
      disable-publishing = false;
      publish-addresses = true;
    };
  };

  services.openssh = {
    enable = true;
    settings.PasswordAuthentication = false;
  };

  users.users.${username}.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBR0fRHiedXs8UV27LKQjG17SpRJT4taAALl9w5FRhmU noib3@skunk"
  ];

  system.stateVersion = "26.11";
}
