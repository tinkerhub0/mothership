{
  github = "muhassinbabumm";
  tier = "medium";
  enabled = true;
  keys = [
       "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOsZMYqCcH0/KRTUwwgV4crGzt8oy71IpRDJ4iOMLtVy muhassinbabumm@gmail.com"
  ];

  publish = [
    { port = 3000; }
    { port = 3001; }
  ];
  
  linger = true;
}
