# resource ceilings per member tier — assert sum(mem) on the host later
{
  small = {
    mem = 1024; # MiB
    vcpu = 1;
    refquota = "10G";
    diskMiB = 16384;
  };
  medium = {
    mem = 2048;
    vcpu = 2;
    refquota = "20G";
    diskMiB = 32768;
  };
  large = {
    mem = 4096;
    vcpu = 4;
    refquota = "40G";
    diskMiB = 65536;
  };
  # operator playground — do not hand out lightly
  god = {
    mem = 30720; # MiB · 30G
    vcpu = 8;
    refquota = "200G";
    diskMiB = 262144;
  };
}
