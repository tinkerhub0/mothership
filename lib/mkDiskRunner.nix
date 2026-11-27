{
  pkgs,
  lib,
  memberName,
  tier,
  mac,
  tapId,
  image,
  helpers,
  networkArgs ? null,
}:
let
  qemu = pkgs.qemu_kvm.override { nixosTestRunner = true; };
  network =
    if networkArgs != null then
      networkArgs
    else
      [
        "-netdev"
        "tap,id=member,ifname=${tapId},script=no,downscript=no"
        "-device"
        "virtio-net-pci,netdev=member,mac=${mac}"
      ];
  run = pkgs.writeShellScript "member-${memberName}-run" ''
    set -euo pipefail
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        qemu
        pkgs.jq
      ]
    }
    if [[ ! -e machine.qcow2 ]]; then
      if [[ -e nix-store-overlay.img || -e nix-state.img ]]; then
        echo "${memberName}: legacy VM data exists; migrate it before starting the disk VM" >&2
        exit 1
      fi
      cp --reflink=auto --sparse=always ${image}/nixos.qcow2 machine.qcow2.new
      chmod 0600 machine.qcow2.new
      mv -T machine.qcow2.new machine.qcow2
    fi
    # Expanding a tier must not shrink an existing disk or replace its contents.
    disk_bytes=$(qemu-img info --output=json machine.qcow2 | jq -r '."virtual-size"')
    requested_bytes=$(( ${toString tier.diskMiB} * 1024 * 1024 ))
    if (( requested_bytes > disk_bytes )); then
      qemu-img resize machine.qcow2 "$requested_bytes"
    fi
    exec ${qemu}/bin/qemu-system-x86_64 \
      -name ${lib.escapeShellArg memberName} \
      -machine q35,accel=kvm,memory-backend=mem \
      -cpu host -m ${toString tier.mem} -smp ${toString tier.vcpu} \
      -object memory-backend-memfd,id=mem,size=${toString tier.mem}M,share=on \
      -nodefaults -no-user-config -display none -serial stdio \
      -device VGA \
      -device virtio-rng-pci \
      -drive file=machine.qcow2,format=qcow2,if=virtio,cache=none \
      ${lib.escapeShellArgs network} \
      -chardev socket,id=persist,path=${memberName}-virtiofs-persist.sock \
      -device vhost-user-fs-pci,chardev=persist,tag=persist \
      -qmp unix:${memberName}.qmp,server=on,wait=off
  '';
  shutdown = pkgs.writeScript "member-${memberName}-shutdown" ''
    #!${pkgs.python3}/bin/python3
    import json
    import socket
    import sys
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(10)
        try:
            sock.connect("${memberName}.qmp")
        except (FileNotFoundError, ConnectionRefusedError):
            # A guest-initiated shutdown has already closed its monitor.
            sys.exit(0)
        with sock.makefile("rwb", buffering=0) as stream:
            greeting = stream.readline()
            if not greeting:
                sys.exit(0)
            json.loads(greeting)
            for command in ("qmp_capabilities", "system_powerdown"):
                stream.write((json.dumps({"execute": command}) + "\n").encode())
                while True:
                    line = stream.readline()
                    if not line:
                        sys.exit(0)
                    response = json.loads(line)
                    if "error" in response:
                        raise RuntimeError(response["error"])
                    if "return" in response:
                        break
  '';
  virtiofs = pkgs.writeShellScript "member-${memberName}-virtiofs" ''
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.util-linux
        pkgs.systemd
      ]
    }
    exec ${helpers}/bin/virtiofsd-run
  '';
in
pkgs.runCommand "member-${memberName}-disk-runner"
  {
    passthru = {
      supportsNotifySocket = false;
      registerWithMachined = false;
      bootstrapImage = image;
      tapMultiQueue = false;
    };
  }
  ''
    mkdir -p $out/bin
    ln -s ${image}/nixos.qcow2 $out/bootstrap-image
    echo '${
      builtins.toJSON {
        backend = "qemu-disk";
        diskMiB = tier.diskMiB;
      }
    }' > $out/storage.json
    ln -s ${run} $out/bin/microvm-run
    ln -s ${shutdown} $out/bin/microvm-shutdown
    ln -s ${qemu}/bin/qemu-system-x86_64 $out/bin/qemu
    ln -s ${qemu}/bin/qemu-img $out/bin/qemu-img
    ln -s ${virtiofs} $out/bin/virtiofsd-run
    for helper in tap-up tap-down; do
      ln -s ${helpers}/bin/$helper $out/bin/$helper
    done
  ''
