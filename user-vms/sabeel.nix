{
  github = "sabeelmuttil";
  tier = "large";
  enabled = true;
  keys = [
       "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINmLRe475hZUiRtzA+z3kYZyiAvnUtc6lVJML9WNr3ve sabeelmuttil@gmail.com"
  ];

  publish = [
    { port = 3000; }
    { subdomain = "tobby"; port = 8787; }
    { subdomain = "sabeel-panel"; port = 9090; }
  ];
  
  linger = true;
}
