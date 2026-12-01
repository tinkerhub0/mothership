# Host monitoring

> **Source of truth:** `modules/monitoring/default.nix` · `modules/monitoring/host-logs.nix` · `modules/monitoring/host-logs.alloy` · `modules/monitoring/dashboards/` · `hosts/mothership/default.nix`

Uptime Kuma checks whether a service answers. This stack helps explain why
mothership is slow or under pressure. On 2026-11-30 the host hung during a
full rebuild; the only clues were "Under memory pressure" messages in journald
and a hard reset by the BMC watchdog. A memory graph would have shown what
happened. This is that graph, plus per-[VM](glossary.md) numbers.

## What runs where

The monitoring services run directly on mothership. The host enables them
with `mothership.monitoring.enable = true`. Turning it off stops the stack
and leaves stored data on disk.

- **Prometheus** (port `9090`) asks the other services for numbers and keeps
  them. Configured on 2026-12-01: scrape every `5s`, keep `30d` of history.
  That is a time limit, not a disk quota — watch free space in the host
  dashboard before increasing it.
- **node_exporter** (port `9100`) reports machine-wide CPU, memory, disks,
  network and systemd unit state. Unit state is the cheapest early warning
  that a VM service died.
- **cAdvisor** (port `8081`) reads Linux **cgroups**, the accounting buckets
  the kernel keeps for groups of processes. It uses `--docker_only=false` so
  it looks at all cgroups, not just containers. Every `microvm@…` service and
  its `microvm-virtiofsd@…` helper has its own cgroup, so those are the
  per-VM lines. Raw cgroups have no `name` label, so the charts group by the
  `id` cgroup path instead.
- **Grafana** (port `3000`) draws the graphs. Prometheus is provisioned as the
  default source. Loki supplies the host service events. All dashboards come
  from this repo.
- **Loki** stores and queries host service events. Grafana and Alloy use its
  HTTP listener on port `3100`. Loki also listens on port `9096` for gRPC,
  its internal service protocol.
- **Grafana Alloy** reads selected entries from the system journal and sends
  them to Loki. Its local status page is on port `12345`.

All listeners bind on `127.0.0.1` only. No firewall ports, public names or mesh
routes are added. Grafana grants anonymous **Viewer** access on loopback:
anyone who can reach the host's loopback can read the measurements and retained
service events. There is no admin password, login form or signup; dashboard
changes belong in git.
Grafana needs a signing key, but no key value is in git or the Nix store. A
one-shot service generates it at first boot in
`/var/lib/mothership/grafana/secret_key`, owned by the `grafana` user; keep
that file with the database if you back up or restore Grafana. Deleting it on
a running install invalidates saved Grafana settings.

## Open the dashboards

From an admin laptop, keep an SSH tunnel open (the same route as
[ops.md](ops.md#getting-in)):

```bash
ssh -N -J root@178.105.120.5 -L 3000:127.0.0.1:3000 root@10.99.0.2
```

Then open <http://localhost:3000> and pick a dashboard:

- **Mothership — host**: CPU idle, memory available against total, load
  average and memory-pressure stalls. A stall value above zero means the
  kernel saw work waiting for memory. Load counts running and waiting
  processes; compare it with the thread count in [metal.md](metal.md), not
  with 100%.
- **Mothership — microVMs**: CPU cores, working-set memory and disk I/O per
  `microvm@…` and `microvm-virtiofsd@…` cgroup. A big virtiofsd number is
  still caused by the VM it serves. Disk charts depend on kernel I/O
  accounting, and guest network traffic is not attributed per VM here.

- **Mothership — host service events** shows service starts, stops and
  failures. Use the **Host metrics** dashboard link to open the graphs with
  the same time range. The `unit` and `event` labels identify each entry.

## Which logs are stored

Alloy reads structured events written by the host systemd manager. The
allowlist is `mothership-git-sync.service`, `prometheus.service`,
`prometheus-node-exporter.service`, `cadvisor.service` and `grafana.service`.
The only event types are `started`, `stopped`, `start-failed` and
`unit-failed`. These events show when deploys and monitoring services
start, stop or fail, so operators can compare those times with gaps or
changes in the metrics.

Each event has a timestamp, a fixed message and the labels `job`, `unit`
and `event`. Alloy discards the original message and other journal fields.
The allowlist excludes service output, SSH and other authentication logs,
kernel logs, member VM and guest application logs, command lines and
credentials. Use the host journal over SSH for deeper diagnosis.

Configured on 2026-12-01: Alloy reads at most one hour back when starting.
Loki keeps events for 72 hours. Its compactor removes expired index
entries and queues log chunks for deletion after a two-hour delay.
Loki stores its data in `/var/lib/loki` on the host's active ext4 filesystem.
Its write limit accepts at most about 260 MB of log payload per 72-hour
retention window (calculated 2026-12-01), plus index and compaction overhead.
The actual allowlisted lifecycle events are much smaller. Check filesystem use
and Loki errors if events stop arriving.

## Check a deploy

After git-sync deploys, on the host:

```bash
systemctl status prometheus prometheus-node-exporter cadvisor grafana loki alloy
curl -fsS http://127.0.0.1:9090/api/v1/targets
curl -fsS http://127.0.0.1:8081/metrics | grep 'id=.*microvm'
systemctl show microvm@omnibox.service -p ControlGroup
journalctl -u cadvisor -u prometheus -u grafana -n 100
curl -fsS http://127.0.0.1:3100/ready
curl -fsSG http://127.0.0.1:3100/loki/api/v1/query_range \
  --data-urlencode 'query={job="mothership-host"}'
journalctl -u loki -u alloy -n 100
du -sh /var/lib/loki
ss -lnt | grep -E ':(3100|9096|12345)[[:space:]]'
```

Every Loki result should carry an allowlisted unit and event. An empty
result is expected in a time range without service transitions. The Loki
and Alloy listeners should all show `127.0.0.1`.

Both scrape targets should have `health: up`. If host charts work but VM
charts are empty, compare the `id` paths above with the dashboard selector
and read the cAdvisor logs. Do not remove `--docker_only=false` to hide the
problem.

Prometheus keeps data in `/var/lib/prometheus2`, Grafana in
`/var/lib/grafana`, and Loki in `/var/lib/loki`. Monitoring data survives
service restarts; there is no metrics or log backup in this change.

## Change a dashboard

Edit the JSON in `modules/monitoring/dashboards/`, or add a scrape job in
`modules/monitoring/default.nix`, and update this page in the same PR. After
deploy Grafana reloads the files from the Nix store; nothing needs to be
clicked in the UI.

## What this does not do

It does not page anyone. There are no alert rules, Alertmanager routes or
notification credentials: choosing thresholds and a destination is still an
operator's job. Credentials for that would have to be sops-encrypted under
`secrets/` with the human recipients from `lib/adminKeys.nix` — never plain
text in Nix, JSON or a PR. Until then, Uptime Kuma remains the "is it up?"
monitor and these dashboards are for figuring out why.
