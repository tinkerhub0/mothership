{
  github = "adeldevs";
  tier = "medium";
  enabled = true;

  keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILWDkMpRvZsk4QawIl0Xy00ghzUGsnWOoF0PV4/yjZFR mrrobot@mrrobot"
  ];

  publish = [
    { port = 3000; }
  ];

  linger = true;
}
