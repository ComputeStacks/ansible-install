# Grafana dashboards

Importable dashboards for a ComputeStacks environment.

| File | What it shows |
|---|---|
| `computestacks-containers.json` | Per-container CPU, memory, network and disk activity: an overview, a triage leaderboard, limit-reached signals (OOM kills, CPU throttling, memory near its limit, container starts) and per-container time series. |

## Importing

In Grafana, go to Dashboards, New, Import, upload the JSON file, and
import. The dashboard has a `Prometheus` variable at the top; pick the
Prometheus datasource that holds the cAdvisor and node_exporter metrics. No
datasource is hardcoded.

## Requirements

* Grafana 11.1 or newer (the deployment, service and container variables use
  `allowCustomValue`, so an ID pasted from the admin is accepted).
* Prometheus scraping cAdvisor and node_exporter with `region` and `node`
  target labels. The Prometheus the `metrics` role builds does this; any
  other Prometheus needs the same labels.
* The "Hide infra containers" box defaults to the same list as
  `metrics_container_ignore_list` in `roles/metrics/defaults/main.yml`
  (without the trailing empty alternative). Keep the two in step by hand.

## Writable-layer row

The collapsed "Container disk (writable layers)" row reads the
`cs_container_writable_*` metrics that cs-agent writes as a textfile.
Per-container values need cs-agent's `metrics.textfile_dir` set and
node_exporter's textfile collector pointed at that directory. Nodes on
overlay2 storage report `cs_container_writable_scan_supported 0` and no
per-container values.

## Disk metrics

cAdvisor here runs with the `disk` metric group off, so
`container_fs_usage_bytes` and `container_fs_limit_bytes` are not exported
and the dashboard does not use them. Block I/O panels use
`container_fs_reads_*` and `container_fs_writes_*` from the `diskIO` group.
