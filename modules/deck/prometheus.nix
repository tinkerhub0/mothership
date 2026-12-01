# prometheus — local host metrics for incident review.
#
# Prometheus and node-exporter bind to loopback. Operators reach the query UI
# with an SSH tunnel; there is deliberately no public, unauthenticated route.
{
  config,
  lib,
  ...
}:
let
  cfg = config.mothership.deck.prometheus;
in
{
  options.mothership.deck.prometheus = {
    enable = lib.mkEnableOption "local Prometheus host metrics";

    port = lib.mkOption {
      type = lib.types.port;
      default = 9090;
      description = "Loopback-only Prometheus query UI port.";
    };

    nodeExporterPort = lib.mkOption {
      type = lib.types.port;
      default = 9100;
      description = "Loopback-only node-exporter metrics port.";
    };

    retentionTime = lib.mkOption {
      type = lib.types.str;
      default = "30d";
      description = "How long Prometheus keeps host metrics.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.port != cfg.nodeExporterPort;
        message = "mothership.deck.prometheus ports must be different";
      }
    ];

    services.prometheus = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = cfg.port;
      retentionTime = cfg.retentionTime;
      globalConfig = {
        scrape_interval = "5s";
        evaluation_interval = "15s";
      };
      scrapeConfigs = [
        {
          job_name = "mothership";
          static_configs = [
            {
              targets = [ "127.0.0.1:${toString cfg.nodeExporterPort}" ];
              labels.instance = "mothership";
            }
          ];
        }
      ];
    };

    services.prometheus.exporters.node = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = cfg.nodeExporterPort;
      openFirewall = false;
    };

    systemd.services.prometheus = {
      after = [ "prometheus-node-exporter.service" ];
      wants = [ "prometheus-node-exporter.service" ];
    };

    environment.etc."mothership/prometheus.txt".text = ''
      Prometheus (host metrics for incident review)
      local:     http://127.0.0.1:${toString cfg.port}
      retention: ${cfg.retentionTime}
      scrape:    node-exporter every 5 seconds
      data:      /var/lib/${config.services.prometheus.stateDir}/data

      from a laptop:
        ssh -L ${toString cfg.port}:127.0.0.1:${toString cfg.port} mothership@tharavad.xyz
        open http://127.0.0.1:${toString cfg.port}/graph
    '';
  };
}
