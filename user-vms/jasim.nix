{
  github = "jasimcm";
  # medium = 2 vCPU · 2 GB RAM · 20 GB disk. Runs a Telegram reel bot: speech
  # recognition (faster-whisper) plus 1080p video encoding doesn't fit in 1 GB.
  tier = "medium";
  enabled = true;
  # keeps the bot's user services running after logout and starts them at boot
  linger = true;
  keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKGbMWrUJNotIaiGFlmNP9aXISxLixuaDBFCm+aKe83U"
  ];
  # no publish: the bot polls Telegram, nothing has to reach it from outside
}
