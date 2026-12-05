# Your VM's disk

> **Source of truth:** lib/mkPersistentMember.nix · lib/mkDiskRunner.nix · modules/microvms/default.nix · scripts/member-disk-*

Each migrated member has a bootable disk containing their operating system,
bootloader, Nix store, configuration, home directory and application data.
The disk stays attached across restarts and host deployments.

The host manages membership, CPU, RAM and the public routes. It creates a
starter disk once. A later host build never installs that starter image over
an existing disk and never selects a different guest OS generation.

## Changing your system

Edit /etc/nixos/configuration.nix, then run:

    sudo nixos-rebuild switch --flake /etc/nixos#you

Replace "you" with the configuration name in your /etc/nixos/flake.nix.
This applies the configuration and saves a boot entry. A reboot uses your
selected generation from the disk. You can also use nixos-rebuild boot or
select an older generation in GRUB, the disk's bootloader.

Files in /etc, /root, /home, /var/lib and /nix are persistent.
Packages installed with nix profile keep their registrations and profiles.
Enable services in your NixOS configuration to have them start after reboot.
Running processes and memory are restarted, as on an ordinary server.
/run, /proc, /sys and /dev contain runtime or kernel state.

Your guest firewall belongs to your configuration too. When publishing a new
port, allow it in networking.firewall.allowedTCPPorts, rebuild your VM, and
add the matching publish entry to your member file in this repository.
Keep the bastion's SSH public key in your guest configuration if you want
the public SSH entry point to keep working.

Your member file supplies the initial SSH keys and guest settings. After
creation, rotate keys or change guest options inside your VM too; editing
the starter definition does not replace your running configuration.

## Sizes and lifecycle

Configured disk capacities on 2026-11-24:

| Tier | Whole VM disk |
|---|---|
| small | 16 GiB |
| medium | 32 GiB |
| large | 64 GiB |
| god | 256 GiB |

These sizes include the operating system and your data. Images allocate host
space as data is written. A larger tier grows the disk at its next start;
the starter configuration grows the partition and filesystem on boot.
A smaller tier never automatically shrinks or replaces an existing disk.

The host stores each disk at /var/lib/microvms/<name>/machine.qcow2.
Host deployments leave a running disk VM alone. A guest reboot boots the
same disk. A guest power-off leaves it stopped until an operator starts it.
Host CPU and RAM changes take effect when the VM process is next started.

Persistence is not a backup: the disk lives on mothership's existing ext4
storage. Hardware loss still needs off-machine backups. Changing this
storage model does not require enabling ZFS or reformatting the host.

## Moving an existing VM

An old VM has a temporary root filesystem. It must be exported before its
first restart into the disk-backed configuration. The runner refuses to
create a blank disk when it finds the old writable-store disk.

After deploying the disk-capable host definition, run from an operator's
laptop:

    scripts/member-disk-migrate you          # read-only plan
    scripts/member-disk-migrate you --apply

Migrate one VM at a time. The script stops its services gracefully, captures
its temporary files, home, package files and Nix registrations, and validates
the import in a separate VM without network access. It keeps the original
VM until that import succeeds, then switches it to the prepared disk.
The script verifies the new root filesystem and all exported Nix
registrations. A locally switched OS generation requires separate review
before migration.

Exports stay private under the member's /persist/.disk-migration directory.
The previous store disks and home directory are retained. Do not delete
them until the member has verified their applications and a backup exists.
If preparation fails, the export unit can resume the old services; it also
has a timeout so an abandoned migration does not leave them stopped forever.

The new disk keeps existing /etc/nixos files. Its previous hardware file
is saved under /var/lib/mothership-disk/; the disk-compatible version is
installed as hardware-configuration.nix and mothership-hardware.nix.
An existing custom flake must import the disk-compatible hardware module
before its next rebuild. The working starter configuration is retained in
/var/lib/mothership-disk/bootstrap-nixos.

## Testing

On a Linux KVM host, build and run:

    nix build .#test-member-persistence
    sudo ./result/bin/test-member-persistence

Also build and run the old-to-new migration test:

    nix build .#test-member-migration
    sudo ./result/bin/test-member-migration

This boots a real disk VM, writes configuration and application files,
installs a package, selects a different OS generation with an enabled
service, and reboots. It then starts the same disk with a host runner whose
starter image has changed. The check fails if any of those member changes
is lost. Test artifacts are kept under
/var/lib/mothership/persistence-work/ for inspection.
The migration test exports a temporary-root VM, validates an isolated import,
checks recovery of the original services, and verifies the imported files
and package registrations on the new disk.
