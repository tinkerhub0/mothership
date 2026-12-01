{
  config,
  lib,
  pkgs,
  ...
}:
let
  dataDir = config.services.loki.dataDir;
  dataset = "tank/monitoring-loki";
in
{
  config = lib.mkIf config.mothership.monitoring.enable {
    services.loki = {
      enable = true;
      configuration = {
        auth_enabled = false;
        analytics.reporting_enabled = false;
        server = {
          http_listen_address = "127.0.0.1";
          http_listen_port = 3100;
          grpc_listen_address = "127.0.0.1";
          grpc_listen_port = 9096;
        };
        common = {
          instance_addr = "127.0.0.1";
          path_prefix = dataDir;
          ring.kvstore.store = "inmemory";
          replication_factor = 1;
          storage.filesystem = {
            chunks_directory = "${dataDir}/chunks";
            rules_directory = "${dataDir}/rules";
          };
        };
        schema_config.configs = [
          {
            from = "2026-12-01";
            store = "tsdb";
            object_store = "filesystem";
            schema = "v13";
            index = {
              prefix = "index_";
              period = "24h";
            };
          }
        ];
        compactor = {
          working_directory = "${dataDir}/compactor";
          retention_enabled = true;
          delete_request_store = "filesystem";
          retention_delete_delay = "2h";
        };
        limits_config = {
          retention_period = "72h";
          reject_old_samples_max_age = "72h";
          ingestion_rate_mb = 0.001;
          ingestion_burst_size_mb = 0.064;
          max_line_size = 256;
          max_global_streams_per_user = 32;
          discover_service_name = [ ];
          allow_structured_metadata = false;
        };
      };
    };

    # Keep Loki on its own quota even if compaction falls behind.
    systemd.services.mothership-loki-storage = {
      description = "Prepare quota-limited Loki storage";
      after = [ "zfs-import.target" ];
      unitConfig.RequiresMountsFor = [ "/var" ];
      path = [
        config.boot.zfs.package
        pkgs.coreutils
        pkgs.util-linux
      ];
      serviceConfig.Type = "oneshot";
      script = ''
        if ! zfs list -H -o name ${dataset} >/dev/null 2>&1; then
          zfs create -o mountpoint=${dataDir} -o quota=1G ${dataset}
        fi
        zfs set quota=1G ${dataset}
        if ! findmnt --noheadings --mountpoint ${dataDir} --source ${dataset} >/dev/null; then
          zfs mount ${dataset}
        fi
        findmnt --noheadings --mountpoint ${dataDir} --source ${dataset} >/dev/null
        chown loki:loki ${dataDir}
        chmod 0700 ${dataDir}
      '';
    };

    systemd.services.loki = {
      requires = [ "mothership-loki-storage.service" ];
      after = [ "mothership-loki-storage.service" ];
      serviceConfig.UMask = "0077";
    };
    users.users.loki.createHome = lib.mkForce false;

    services.alloy = {
      enable = true;
      extraFlags = [
        "--server.http.listen-addr=127.0.0.1:12345"
        "--disable-reporting"
      ];
    };
    environment.etc."alloy/config.alloy".source = ./host-logs.alloy;

    services.grafana.provision.datasources.settings.datasources = [
      {
        name = "Loki";
        uid = "loki";
        type = "loki";
        access = "proxy";
        url = "http://127.0.0.1:3100";
        editable = false;
      }
    ];
  };
}
