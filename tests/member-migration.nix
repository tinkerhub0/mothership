# Exercise export, abandoned-export recovery and import with real old/new VMs.
{
  nixpkgs,
  microvm,
  system,
}:
let
  pkgs = nixpkgs.legacyPackages.${system};
  lib = pkgs.lib;
  memberName = "migrate-test";
  tier = (import ../lib/tiers.nix).small;
  mac = "02:00:00:00:fa:02";
  tapId = "migrate-test";
  base = "/var/lib/mothership/persistence-work/migration-test";
  share = "${base}/share";
  oldState = "${base}/old";
  newState = "${base}/new";
  legacy =
    (import ../lib/mkMemberVM.nix {
      inherit lib memberName;
      member = {
        storage = "legacy";
        keys = [ (import ../lib/bastionPubKey.nix) ];
      };
      mesh = {
        serverUrl = "http://127.0.0.1:1";
      };
    }).guest;
  old = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [
      microvm.nixosModules.microvm
      legacy
      ({ lib, ... }: {
        services.tailscale.enable = lib.mkForce false;
        fileSystems."/var/lib/tailscale".enable = false;
        microvm = {
          hypervisor = lib.mkForce "qemu";
          mem = lib.mkForce 1024;
          interfaces = lib.mkForce [ ];
          shares = lib.mkForce [
            {
              proto = "virtiofs";
              tag = "ro-store";
              source = "/nix/store";
              mountPoint = "/nix/.ro-store";
            }
            {
              proto = "virtiofs";
              tag = "persist";
              source = share;
              mountPoint = "/persist";
            }
          ];
        };
        environment.systemPackages = [ pkgs.hello ];
        systemd.services.migration-setup = {
          wantedBy = [ "multi-user.target" ];
          after = [
            "nix-daemon.service"
            "systemd-tmpfiles-setup.service"
          ];
          path = with pkgs; [
            bash
            coreutils
            nix
            systemd
          ];
          serviceConfig.Type = "oneshot";
          script = ''
            if test -d /persist/.disk-migration; then exit 0; fi
            mkdir -p /etc/nixos /var/lib/personal-data /home/another-user
            echo legacy-config > /etc/nixos/member-file.nix
            echo legacy-root > /root/personal-file
            echo legacy-app > /var/lib/personal-data/value
            echo legacy-home > /home/${memberName}/personal-file
            echo another-home > /home/another-user/personal-file
            nix profile install --offline --profile /root/personal-profile ${pkgs.hello}
            systemd-run --collect --unit=mothership-disk-export --slice=mothership-migration.slice \
              --setenv=PATH=/run/current-system/sw/bin:/run/wrappers/bin \
              ${pkgs.bash}/bin/bash /persist/export
          '';
        };
        systemd.services.migration-resume-check = {
          wantedBy = [ "multi-user.target" ];
          path = with pkgs; [
            coreutils
            systemd
          ];
          serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
          script = ''
            if test -e /persist/.disk-migration/resume; then
              echo resumed > /persist/resumed
              systemctl poweroff --no-block
            fi
          '';
        };
      })
    ];
  };
  new = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [
      microvm.nixosModules.microvm
      (import ../lib/mkPersistentMember.nix {
        inherit
          memberName
          tier
          mac
          tapId
          ;
        member = { };
        keys = [ (import ../lib/bastionPubKey.nix) ];
        publishPorts = [ ];
        serverUrl = "http://127.0.0.1:1";
        persistPath = share;
      })
      ({ lib, ... }: {
        services.tailscale.enable = lib.mkForce false;
        systemd.services.migration-check = {
          wantedBy = [ "multi-user.target" ];
          path = with pkgs; [
            coreutils
            gnugrep
            nix
            systemd
            util-linux
          ];
          serviceConfig.Type = "oneshot";
          script = ''
            set -euo pipefail
            test "$(findmnt -no FSTYPE /)" = ext4
            grep -qx legacy-config /etc/nixos/member-file.nix
            grep -qx legacy-root /root/personal-file
            grep -qx legacy-app /var/lib/personal-data/value
            grep -qx legacy-home /home/${memberName}/personal-file
            test ! -L /home/${memberName}
            grep -qx another-home /home/another-user/personal-file
            /root/personal-profile/bin/hello | grep -q 'Hello, world!'
            nix path-info ${pkgs.hello}
            xargs -r nix-store --check-validity < /persist/.disk-migration/registered-store-paths
            echo imported > /persist/result
            systemctl poweroff --no-block
          '';
        };
      })
    ];
  };
  runner = import ../lib/mkDiskRunner.nix {
    inherit
      pkgs
      lib
      memberName
      tier
      mac
      tapId
      ;
    image = new.config.microvm.declaredRunner.bootstrapImage;
    helpers = new.config.microvm.runner.qemu;
    networkArgs = [ ];
  };
in
pkgs.writeShellApplication {
  name = "test-member-migration";
  runtimeInputs = with pkgs; [
    coreutils
    gnugrep
    systemd
  ];
  text = ''
    [[ "$EUID" == 0 && ! -e ${base} ]]
    install -d -m 0700 ${share} ${oldState} ${newState}
    cp ${../scripts/member-disk-export} ${share}/export
    trap 'systemctl stop mothership-migration-test-old.service mothership-migration-test-new.service mothership-migration-test-virtiofs.service || true' EXIT
    systemd-run --unit=mothership-migration-test-virtiofs \
      --property=WorkingDirectory=${oldState} --property=Type=notify --property=NotifyAccess=all \
      --setenv=PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.systemd ]} \
      ${old.config.microvm.declaredRunner}/bin/virtiofsd-run
    systemd-run --unit=mothership-migration-test-old \
      --property=WorkingDirectory=${oldState} \
      --setenv=PATH=${
        lib.makeBinPath [
          pkgs.coreutils
          pkgs.util-linux
        ]
      } \
      ${old.config.microvm.declaredRunner}/bin/microvm-run
    for _ in $(seq 1 900); do
      [[ ! -f ${share}/.disk-migration/ready ]] || break
      sleep 1
    done
    test -f ${share}/.disk-migration/ready
    systemd-run --unit=mothership-migration-test-new --property=Type=notify --property=NotifyAccess=all \
      --property=WorkingDirectory=${newState} ${runner}/bin/virtiofsd-run
    cd ${newState}
    timeout 600 ${runner}/bin/microvm-run > import.log 2>&1
    grep -qx prepared ${share}/.disk-migration/import-result
    test ! -f ${share}/.disk-migration/import-failed
    # Recover the original, proving the interrupted-migration path starts its services.
    touch ${share}/.disk-migration/resume
    for _ in $(seq 1 60); do
      [[ ! -f ${share}/resumed ]] || break
      sleep 1
    done
    grep -qx resumed ${share}/resumed
    test ! -f ${share}/.disk-migration/ready
    systemctl restart mothership-migration-test-new.service
    timeout 180 ${runner}/bin/microvm-run > boot.log 2>&1
    grep -qx imported ${share}/result
    echo 'PASS: quiesced export, recovery, isolated import, user configuration, home, root, app data and package registrations'
  '';
}
