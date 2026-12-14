# A member gets a bootable disk once. Subsequent host builds never install
# their OS again: GRUB, the kernel, Nix profiles and system state live on disk.
{
  memberName,
  member,
  tier,
  keys,
  mac,
  tapId,
  publishPorts,
  serverUrl,
  bootstrapExtraPaths ? [ ],
  persistPath ? "/var/lib/mothership/users/${memberName}",
}:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  lock = builtins.fromJSON (builtins.readFile ../flake.lock);
  seed = {
    networking.hostName = memberName;
    networking.useNetworkd = true;
    systemd.network.enable = true;
    systemd.network.networks."10-eth" = {
      matchConfig.MACAddress = mac;
      networkConfig = {
        DHCP = "yes";
        IPv6AcceptRA = false;
      };
    };
    networking.firewall.allowedTCPPorts = [ 22 ] ++ publishPorts;
    networking.firewall.allowedUDPPorts = [ 41641 ];
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "prohibit-password";
      };
    };
    users.users = {
      ${memberName} = {
        isNormalUser = true;
        linger = member.linger or false;
        extraGroups = [ "wheel" ];
        openssh.authorizedKeys.keys = keys;
      };
      root.openssh.authorizedKeys.keys = keys;
    };
    security.sudo.wheelNeedsPassword = false;
    programs.nix-ld.enable = member.nixLd or false;
    nix.settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      trusted-users = [
        "root"
        "@wheel"
        memberName
      ];
      allowed-users = [ "*" ];
    };
    services.tailscale = {
      enable = true;
      openFirewall = true;
      authKeyFile = "/persist/tailscale.authkey";
      extraUpFlags = [
        "--login-server=${serverUrl}"
        "--hostname=${memberName}"
        "--accept-dns=true"
      ];
    };
    system.stateVersion = "25.05";
  };
  hardware = {
    boot.loader.grub = {
      enable = true;
      device = "/dev/vda";
      configurationLimit = 10;
      extraConfig = ''
        serial --unit=0 --speed=115200 --word=8 --parity=no --stop=1
        terminal_input serial
        terminal_output serial
      '';
    };
    boot.initrd.availableKernelModules = [
      "virtio_pci"
      "virtio_blk"
      "virtio_net"
      "virtiofs"
    ];
    boot.kernelParams = [ "console=ttyS0" ];
    boot.growPartition = true;
    boot.tmp.useTmpfs = false;
    fileSystems = {
      "/" = {
        device = "/dev/disk/by-label/nixos";
        fsType = "ext4";
        autoResize = true;
      };
      "/persist" = {
        device = "persist";
        fsType = "virtiofs";
        neededForBoot = true;
      };
    };
  };
  nixString = lib.strings.escapeNixString;
  hardwareFile = pkgs.writeText "hardware-configuration.nix" ''
    { ... }: builtins.fromJSON ${nixString (builtins.toJSON hardware)}
  '';
  configurationFile = pkgs.writeText "configuration.nix" ''
    { pkgs, ... }: {
      imports = [ ./hardware-configuration.nix ];
      config = (builtins.fromJSON ${nixString (builtins.toJSON seed)}) // {
        environment.systemPackages = with pkgs; [ curl git htop vim python3 ];
      };
    }
  '';
  flakeFile = pkgs.writeText "flake.nix" ''
    {
      inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
      outputs = { nixpkgs, ... }: {
        nixosConfigurations.${nixString memberName} = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          modules = [ ./configuration.nix ];
        };
      };
    }
  '';
  lockFile = pkgs.writeText "flake.lock" (
    builtins.toJSON {
      version = 7;
      root = "root";
      nodes = {
        root.inputs.nixpkgs = "nixpkgs";
        nixpkgs = lock.nodes.nixpkgs;
      };
    }
  );
  importer = pkgs.writeShellScript "member-disk-import" ''
    export PATH=${
      lib.makeBinPath (
        with pkgs;
        [
          bash
          coreutils
          gnutar
          util-linux
          nix
          busybox
        ]
      )
    }
    exec unshare --mount --propagation private ${pkgs.bash}/bin/bash ${../scripts/member-disk-import} ${lib.escapeShellArg memberName}
  '';
  image = import "${pkgs.path}/nixos/lib/make-disk-image.nix" {
    inherit pkgs lib config;
    name = "member-${memberName}-bootstrap";
    diskSize = tier.diskMiB;
    partitionTableType = "legacy";
    format = "qcow2";
    copyChannel = false;
    additionalPaths = bootstrapExtraPaths;
    contents =
      map
        (entry: {
          source = entry.source;
          target = "/etc/nixos/${entry.name}";
          mode = "0644";
        })
        [
          {
            name = "configuration.nix";
            source = configurationFile;
          }
          {
            name = "hardware-configuration.nix";
            source = hardwareFile;
          }
          {
            name = "flake.nix";
            source = flakeFile;
          }
          {
            name = "flake.lock";
            source = lockFile;
          }
        ];
  };
in
{
  imports = [
    seed
    hardware
  ];

  # Keep the existing host lifecycle and TAP/virtiofs helpers. The guest itself
  # is ordinary NixOS with its own bootloader and store, not a direct-kernel VM.
  microvm = {
    guest.enable = false;
    hypervisor = "qemu";
    storeOnDisk = false;
    vcpu = tier.vcpu;
    mem = tier.mem;
    interfaces = [
      {
        type = "tap";
        id = tapId;
        inherit mac;
      }
    ];
    shares = [
      {
        proto = "virtiofs";
        tag = "persist";
        source = persistPath;
        mountPoint = "/persist";
      }
    ];
    declaredRunner = import ./mkDiskRunner.nix {
      inherit
        pkgs
        lib
        memberName
        tier
        mac
        tapId
        image
        ;
      helpers = config.microvm.runner.qemu;
    };
  };

  environment.systemPackages = with pkgs; [
    curl
    git
    htop
    vim
    python3
  ];

  system.activationScripts.memberDiskImport = {
    deps = [ "specialfs" ];
    text = "${importer}";
  };
  system.activationScripts.etc.deps = [ "memberDiskImport" ];
  system.activationScripts.users.deps = [ "memberDiskImport" ];
}
