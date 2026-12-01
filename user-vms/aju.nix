{
  github = "fahshad-aju";
  tier = "large";
  enabled = true;
  linger = true;
  keys = [
       "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOishtNlqu25axZNw8NXsPhizC2djkxaPNz7pKuOZH8H arch"
       "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBgo7dmuJq/8IxcQjKEfz0xprnn1hnvfJIJ/jsGOx/B0 u0_a983@localhost" #Android
  ];
  publish = [
    { port = 3000; }
    { subdomain = "dashboard"; port = 8000; }
  ];
}
