# The NixOS partition of stolen-bride's internal disk, with GPT name "nixos": a
# LUKS2 container holding one btrfs filesystem with the subvolumes @root, @nix
# and @home. The EFI system partition is the one Gravity's installer creates.
{
  config,
  inputs,
  ...
}:

let
  mountOptions = [
    "compress=zstd"
    "noatime"
  ];
in
{
  imports = [ inputs.disko.nixosModules.disko ];

  disko.devices.disk.nixos = {
    type = "disk";
    device = "/dev/disk/by-partlabel/nixos";
    content = {
      type = "luks";
      name = "cryptroot";
      settings = {
        allowDiscards = true;
        bypassWorkqueues = true;
        # The passphrase prompt never gives up. The passphrase is typed blind
        # on a Bluetooth keyboard, and a failed unlock would mean a power
        # cycle.
        crypttabExtraOpts = [ "tries=0" ];
      };
      content = {
        type = "btrfs";
        extraArgs = [
          "--label"
          "nixos"
        ];
        subvolumes = {
          "@root" = {
            mountpoint = "/";
            inherit mountOptions;
          };
          "@nix" = {
            mountpoint = "/nix";
            inherit mountOptions;
          };
          "@home" = {
            mountpoint = "/home";
            inherit mountOptions;
          };
        };
      };
    };
  };

  fileSystems."/boot" = {
    device = config.hardware.m4mini.espDevice;
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };
}
