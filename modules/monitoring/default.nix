# Private host and microVM monitoring. Everything listens on 127.0.0.1:
# reach Grafana over SSH, never through a public or mesh port.
# cAdvisor uses --docker_only=false so raw systemd cgroups are collected;
# each microVM and its virtiofsd helper has its own cgroup and shows up here.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Kept in /var/lib, generated at first boot, never in git or the Nix store.
  secretKeyFile = "/var/lib/mothership/grafana/secret_key";
in
{
  imports = [ ./host-logs.nix ];

  options.mothership.monitoring.enable = lib.mkEnableOption "private host and microVM monitoring";

  config = lib.mkIf config.mothership.monitoring.enable {
    services.prometheus = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = 9090;
      retentionTime = "30d";
      globalConfig.scrape_interval = "5s";
      exporters.node = {
        enable = true;
        listenAddress = "127.0.0.1";
        port = 9100;
        openFirewall = false;
        # unit state is the cheapest early warning that a VM service died.
        enabledCollectors = [
          "systemd"
          "processes"
        ];
      };
      scrapeConfigs = [
        {
          job_name = "node";
          static_configs = [
            {
              targets = [ "127.0.0.1:9100" ];
              labels.instance = "mothership";
            }
          ];
        }
        {
          job_name = "cadvisor";
          static_configs = [
            {
              targets = [ "127.0.0.1:8081" ];
              labels.instance = "mothership";
            }
          ];
        }
      ];
    };

    services.cadvisor = {
      enable = true;
      listenAddress = "127.0.0.1";
      port = 8081;
      extraOptions = [ "--docker_only=false" ];
    };

    # Grafana 26.05 requires a signing key but has no default. Generate it on
    # the box once; a state directory survives rebuilds, so saved settings
    # keep working. The file provider reads it at runtime, so no key enters
    # the Nix store.
    systemd.services.mothership-grafana-secret = {
      description = "Generate Grafana signing key on first boot";
      before = [ "grafana.service" ];
      serviceConfig = {
        Type = "oneshot";
        User = "grafana";
        Group = "grafana";
        StateDirectory = "mothership/grafana";
        StateDirectoryMode = "0750";
        UMask = "0077";
      };
      script = ''
        if [ ! -s ${secretKeyFile} ]; then
          ${lib.getExe pkgs.openssl} rand -hex 32 > ${secretKeyFile}
        fi
      '';
    };

    systemd.services.grafana = {
      requires = [ "mothership-grafana-secret.service" ];
      after = [ "mothership-grafana-secret.service" ];
    };

    services.grafana = {
      enable = true;
      settings = {
        server = {
          http_addr = "127.0.0.1";
          http_port = 3000;
          domain = "localhost";
        };
        # SSH authenticates operators. No admin password or login form:
        # anyone who can reach loopback can read the dashboards.
        security = {
          disable_initial_admin_creation = true;
          secret_key = "$__file{${secretKeyFile}}";
        };
        "auth.anonymous" = {
          enabled = true;
          org_role = "Viewer";
        };
        auth.disable_login_form = true;
        users.allow_sign_up = false;
        analytics = {
          reporting_enabled = false;
          check_for_updates = false;
        };
      };
      provision = {
        enable = true;
        datasources.settings.datasources = [
          {
            name = "Prometheus";
            uid = "prometheus";
            type = "prometheus";
            access = "proxy";
            url = "http://127.0.0.1:9090";
            isDefault = true;
            editable = false;
          }
        ];
        dashboards.settings.providers = [
          {
            name = "mothership";
            options.path = ./dashboards;
            disableDeletion = true;
            allowUiUpdates = false;
          }
        ];
      };
    };
  };
}
