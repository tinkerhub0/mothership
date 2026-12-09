{
  github = "sreeshrag";
  tier = "small";
  enabled = true;

  keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHLB1Q7GQeq2Z7yKuaak2nOF9q/ePdsdvOfQRnErOKUg sreeshrag-tharavad"
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIE2RxkI8XxoXt14EmX9vSmYuVXXuaWtxQoPArpPhU1+Q sreeshrag@gmail.com"
  ];

  publish = [
    { port = 3000; }
  ];
}
