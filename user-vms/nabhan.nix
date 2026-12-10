{
  github = "nabhan-007";
  tier = "small";
  enabled = true;
  keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBO58KTwtAYEwKm9+4ugU6dr3STBhn7PJHvL+6wXk0ci windows-client"
  ];
  publish = [
    { port = 3000; } # → https://nabhan.tharavad.xyz
  ];
}
