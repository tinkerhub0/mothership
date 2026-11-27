# Boots an actual member disk, changes its OS generation, reboots, and then
# starts it using a host runner whose bootstrap image has changed.
{
  nixpkgs,
  microvm,
  system,
}:
let
  pkgs = nixpkgs.legacyPackages.${system};
  lib = pkgs.lib;
  memberName = "persist-test";
  tier = (import ../lib/tiers.nix).small;
  mac = "02:00:00:00:fa:01";
  tapId = "persist-test";
  share = "/var/lib/mothership/persistence-work/integration-share";
  state = "/var/lib/mothership/persistence-work/integration-vm";
  factory =
    extraPaths:
    import ../lib/mkPersistentMember.nix {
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
      bootstrapExtraPaths = extraPaths;
    };
  checkService = { pkgs, ... }: {
    services.tailscale.enable = lib.mkForce false;
    systemd.services.persistence-check = {
      wantedBy = [ "multi-user.target" ];
      after = [ "nix-daemon.service" ];
      path = with pkgs; [
        bash
        coreutils
        gnugrep
        util-linux
        nix
        systemd
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.bash}/bin/bash /persist/check/run";
      };
    };
  };
  next = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [
      microvm.nixosModules.microvm
      (factory [ ])
      checkService
      {
        environment.etc."member-selected-generation".text = "member-owned\n";
        systemd.services.personal-service = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig.Type = "oneshot";
          script = "echo enabled-service-survived > /var/lib/personal-service-result";
        };
      }
    ];
  };
  first = nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [
      microvm.nixosModules.microvm
      (factory [
        next.config.system.build.toplevel
        pkgs.hello
      ])
      checkService
    ];
  };
  helpers = first.config.microvm.runner.qemu;
  runner =
    image:
    import ../lib/mkDiskRunner.nix {
      inherit
        pkgs
        lib
        memberName
        tier
        mac
        tapId
        image
        helpers
        ;
      networkArgs = [
        "-netdev"
        "user,id=member"
        "-device"
        "virtio-net-pci,netdev=member,mac=${mac}"
      ];
    };
  initialRunner = runner first.config.microvm.declaredRunner.bootstrapImage;
  changedRunner = runner (
    pkgs.runCommand "changed-host-bootstrap" { } ''
      mkdir -p $out
      echo "Replacing an existing member disk with this must fail the test" > $out/nixos.qcow2
    ''
  );
  guestCheck = pkgs.writeShellScript "member-persistence-check" ''
    set -euo pipefail
    phase=$(cat /persist/check/phase)
    if [[ "$phase" == 1 ]]; then
      [[ "$(findmnt -no FSTYPE /)" == ext4 ]]
      mkdir -p /etc/nixos /var/lib/personal-data
      echo '# member configuration edit' >> /etc/nixos/configuration.nix
      echo root-file-survived > /root/personal-file
      echo application-data-survived > /var/lib/personal-data/value
      nix profile install --offline --profile /root/personal-profile ${pkgs.hello}
      nix-env --profile /nix/var/nix/profiles/system --set ${next.config.system.build.toplevel}
      ${next.config.system.build.toplevel}/bin/switch-to-configuration boot
      echo 2 > /persist/check/phase
      sync
      systemctl reboot --no-block
    else
      grep -q '# member configuration edit' /etc/nixos/configuration.nix
      grep -qx root-file-survived /root/personal-file
      grep -qx application-data-survived /var/lib/personal-data/value
      grep -qx member-owned /etc/member-selected-generation
      /root/personal-profile/bin/hello | grep -q 'Hello, world!'
      nix path-info ${pkgs.hello}
      systemctl is-enabled personal-service.service
      systemctl start personal-service.service
      grep -qx enabled-service-survived /var/lib/personal-service-result
      if [[ "$phase" == 2 ]]; then
        echo 3 > /persist/check/phase
        echo guest-reboot-passed > /persist/check/first-result
      elif [[ "$phase" == 3 ]]; then
        echo host-update-passed > /persist/check/result
      else
        exit 1
      fi
      sync
      systemctl poweroff --no-block
    fi
  '';
in
pkgs.writeShellApplication {
  name = "test-member-persistence";
  runtimeInputs = with pkgs; [
    coreutils
    gnugrep
    systemd
  ];
  text = ''
    [[ "$EUID" == 0 ]] || { echo 'Run as root on a Linux KVM host' >&2; exit 1; }
    [[ ! -e ${state} && ! -e ${share} ]] || {
      echo 'Test state already exists; inspect and archive it before another run' >&2
      exit 1
    }
    install -d -m 0700 ${state} ${share}/check
    cp ${guestCheck} ${share}/check/run
    echo 1 > ${share}/check/phase
    trap 'systemctl stop mothership-persistence-test-virtiofs.service || true' EXIT
    systemd-run --unit=mothership-persistence-test-virtiofs \
      --property=WorkingDirectory=${state} --property=Type=notify --property=NotifyAccess=all \
      ${initialRunner}/bin/virtiofsd-run
    cd ${state}
    timeout 240 ${initialRunner}/bin/microvm-run > boot-1.log 2>&1
    grep -qx guest-reboot-passed ${share}/check/first-result
    systemctl restart mothership-persistence-test-virtiofs.service
    timeout 180 ${changedRunner}/bin/microvm-run > boot-2.log 2>&1
    grep -qx host-update-passed ${share}/check/result
    echo 'PASS: files, package registrations, enabled services and the selected OS generation survived guest reboot and host bootstrap replacement'
  '';
}
