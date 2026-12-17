# node_observability

The node-side observability containers — `cadvisor` (container metrics, scraped
by the metrics host) and `fluentd` (tenant logs, shipped to loki) — plus the
container image preloads the controller expects to find on a node.

| Runs in | Play | Hosts |
| --- | --- | --- |
| `site.yml` | "Node base stack" | `nodes` |
| `add-region.yml` | "New node base stack" | `nodes` (the new node) |
| `maintain-nodes.yml` (via `node_upgrade` `tasks_from: maintain`) | "Maintain the nodes, one at a time" | `maintain_node_targets` (live nodes, inside a maintenance hold) |
| `upgrade-docker.yml`, `unseal.yml` | not run | — |

**Attach mode:** new node only. **Requires:** docker on the node
(`geerlingguy.docker` and `docker_config`, site.yml's "Docker hosts" play);
`community.docker`.

`node-exporter` is **not** here: `roles/node_exporter` installs it on every
host in the "Base system" play.

## cAdvisor tuning

The unit runs cAdvisor with `-docker_only=true`, explicit housekeeping
intervals and `-enable_metrics=<groups>`. A stock cAdvisor exports every
default metric group, and `-enable_metrics`, when set, replaces
`-disable_metrics` entirely, so `node_observability_cadvisor_metrics` is the
complete list. The default is `cpu, memory, network, diskIO, oom_event, pressure`: the
controller's usage and bandwidth queries, the `ContainerMemoryUsage` alert, the
"CS: Containers" dashboard (including its disk I/O and memory stall panels) and
the OOM queries. `pressure` (PSI stall time) costs six series per container,
about 8% of the total; it shows containers slowed by memory reclaim that never
reach their memory limit.

The `disk` group (`container_fs_usage_bytes`, `container_fs_limit_bytes`) is
off by default. Provisioner-built nodes use Docker's containerd image store,
where cAdvisor reports no per-container filesystem usage, so the group would
only add series. Add `disk` to `node_observability_cadvisor_metrics` on a host
that uses the overlay2 storage driver and whose controller reads
`container_fs_usage_bytes`.

An unknown group makes cAdvisor exit at startup, so `tasks/cadvisor_check.yml`
(included by `tasks/cadvisor.yml`) asserts the list (non-empty, every entry in
`node_observability_cadvisor_metric_groups`) and both intervals
(`^[0-9]+(ms|s|m)$`) before it renders the unit; `roles/preflight` checks the
groups across the inventory first. The valid-group list is tied to the pinned
`cadvisor_image`. The scrape interval for the job lives in `roles/metrics`
(`metrics_cadvisor_scrape_interval`).

## Container names are a contract

The containers are named exactly `cadvisor` and `fluentd`. The controller's
prometheus alerting carries an ignore-list matched on these names (v1
`container_ignore_list`), so a renamed system container starts firing tenant
alerts on every node. Do not rename them.

## Convergence

Both units bake their pinned image tag into `ExecStart`, so bumping
`cadvisor_image` / `fluentd_loki_image` in `versions.yml` re-renders the unit
and the handler restarts the container — and *only* then, so a converge never
drops fluentd's buffered log lines.

`fluentd` gets `RestartSec=30`: every tenant container on the node logs through
it, and the whole fleet restarts at once, so a crash loop must back off rather
than hammer docker.

## Host network and bind addresses (firewall-enforceable)

Both containers run with `--network=host` and **no `-p`/`--publish` flags**.
This is not cosmetic: a published container port is DNAT'd by docker in `nat`
PREROUTING and then traverses **forward**, which the `firewall` role's input
chain never sees — and contracts.md rule 7 forbids a forward-hook drop chain
(it would black-hole every published tenant port). A listener on the host
network terminates on the host, so the firewall's matrix entry for
`cs_ports.cadvisor` really is enforcement instead of documented intent. It also
matches how the existing fleet runs these containers.

Binds:

| Listener | Bind | Why |
|---|---|---|
| cadvisor | `0.0.0.0` (`node_observability_cadvisor_listen_ip`) | See below. |
| fluentd forward | `127.0.0.1` (`node_observability_fluentd_forward_bind`) | Only docker's log driver on this same host dials it; the bind, not a firewall rule, is what keeps it off-box. |

**Why cadvisor binds all interfaces rather than `primary_ip`.** The pairwise
address rule in docs/contracts.md makes the scrape address a property of the
*metrics host*, not of the node: prometheus dials a node's **tailscale**
address whenever the metrics host and the node both route over the tailnet
(members, neither with `tailscale_access_only: true`), and its `primary_ip`
otherwise. A cross-region node reached over the tailnet therefore receives a
connection addressed to its tailnet IP, and a socket bound to `primary_ip`
would refuse it — every cross-region node would report no container metrics
while looking healthy. Binding `primary_ip` would only be safe if the scrape
address were always `primary_ip`, which the contract explicitly says it is not.
Since moving to the host network is what made the port filterable in the first
place, the access control belongs in the firewall's input chain (accept 8080
from metrics addresses) rather than in the bind, and the bind stays permissive
so both scrape paths work. Set `node_observability_cadvisor_listen_ip` to
`{{ primary_ip }}` in an environment that never uses tailscale.

The `firewall` role's accepts for `cs_ports.cadvisor` (and
`cs_ports.haproxy_stats`) therefore carry an `iifname "tailscale0"` accept
alongside the metrics host's addresses whenever both ends are tailnet members:
an accept keyed only on the metrics host's `primary_ip`/`public_ip` would drop
a scrape that arrives over `tailscale0` (see `roles/firewall/README.md`,
"Pairwise accepts").

## Loki endpoint (site-scoped)

`https://<this site's metrics host>:{{ cs_ports.metrics_loki }}`, with basic
auth. Metrics hosts are **site-scoped** (docs/contracts.md §Vocabulary): a node
ships its tenant logs to the loki vhost standing in its own physical facility,
not to one platform-wide host. Several metrics hosts in `groups['metrics']` is
the normal multi-site shape, not a warning.

The host comes from `cs_site_metrics_domains[cs_site]` — that site's metrics
host's `metrics_domain`, else the environment-wide `cs_metrics_domain`, which
is what the certificate is issued for — and falls back to
`cs_site_metrics_hosts[cs_site]`'s inventory `primary_ip` (an inventory var,
never a gathered fact, per contracts.md rule 1) only when both are empty. All
three maps are the frozen spellings from `playbooks/group_vars/all/sites.yml`,
consumed here and re-derived nowhere; they reference `hostvars` and so are
**local reads only** (contracts.md hard rule 10), always keyed by this node's
own `cs_site`. The maps are built from a literal `groups['metrics']`.

A **single-site inventory sets `site` nowhere**, every host lands in the site
called `default`, each map holds one key, and the endpoint is that one metrics
host's.

`tasks/main.yml` asserts that exactly one metrics host declares this node's
site. `preflight` already checks the whole inventory; the role-local backstop
is not redundant, because the maps are built by zipping sites onto hosts, so a
second metrics host claiming a site does not error — it wins, and the node
starts shipping every tenant log line to the other facility.

### Credentials

`node_observability_loki_username` and `_password` both come from
`(cs_site_metrics_credentials[cs_site] | default(cs_metrics_credentials_default))`,
per site, with the fallback on the **subscript** rather than on the field
(contracts.md §Site scoping). The username is as load-bearing as the password:
v2 defaults to `loguser`, a v1-built metrics host being attached to may use
something else, and a wrong username 401s with exactly the same symptom as a
wrong password — fluentd ships nothing, docker keeps logging into it, and the
first thing that notices is `validate` at the very end of a converge. Taking
the password per site and leaving the username global would recreate that.

Credentials are written to `/etc/fluentd/loki.env` (0600, `no_log`) and passed
with `docker --env-file`, so the loki password appears neither in the
world-readable unit file nor in a `--diff` run's output.

## Image preloads

`borg_image`, `bastion_image`, `xtrabackup24_image`, `xtrabackup80_image` — all
pinned in `versions.yml`, pulled with `pull: not_present` so a converge only
moves an image when the pin moves. Each is pulled by its pinned variable, so a
task's name and the tag it pulls cannot drift apart.

## Variables

| Variable | Default | Purpose |
|---|---|---|
| `node_observability_cadvisor_container` | `cadvisor` | Container name (contract — see above). |
| `node_observability_fluentd_container` | `fluentd` | Container name (contract). |
| `node_observability_cadvisor_metrics` | `[cpu, memory, network, diskIO, oom_event, pressure]` | cAdvisor metric groups, rendered as `-enable_metrics`. See "cAdvisor tuning". |
| `node_observability_cadvisor_housekeeping_interval` | `10s` | cAdvisor `-housekeeping_interval`. |
| `node_observability_cadvisor_max_housekeeping_interval` | `15s` | cAdvisor `-max_housekeeping_interval`. |
| `node_observability_cadvisor_metric_groups` | the 22 groups of the pinned cAdvisor | Valid names for the list above; re-check when `cadvisor_image` moves. |
| `node_observability_cadvisor_listen_ip` | `0.0.0.0` | cadvisor bind address (see above). |
| `node_observability_fluentd_forward_bind` | `127.0.0.1` | fluentd forward bind — loopback only. |
| `node_observability_fluentd_forward_port` | `9432` | fluentd forward source. Node-local (docker's log driver dials it on this host), so deliberately **not** in `cs_ports`. |
| `node_observability_fluentd_restart_sec` | `30` | systemd backoff. |
| `node_observability_metrics_hosts_in_site` | derived | Metrics hosts declaring this node's site, as a raw list. Only the backstop assert reads it. |
| `node_observability_loki_username` | derived (per site, else `loguser`) | Basic-auth user on this site's loki vhost. |
| `node_observability_loki_password` | derived (per site, else `loki_basic_auth_password`) | Basic-auth password. |
| `node_observability_loki_host` | derived | This site's metrics domain, else that host's `primary_ip`. |
| `node_observability_loki_endpoint` | derived | See above. |
| `node_observability_preload_images` | four pinned images | Preloads. |

Consumed, not owned: `cadvisor_image`, `fluentd_loki_image`, `borg_image`,
`bastion_image`, `xtrabackup24_image`, `xtrabackup80_image` (versions.yml),
`cs_ports.cadvisor`, `cs_ports.metrics_loki`, and — from
`playbooks/group_vars/all/sites.yml`, frozen spellings — `cs_site`,
`cs_site_metrics_hosts`, `cs_site_metrics_domains` (local reads only),
`cs_site_metrics_credentials`, `cs_metrics_credentials_default`. Those last two
resolve `cs_metrics_domain`, `loki_basic_auth_password` and
`acme_web_loki_username` for a site that names no override of its own; this
role never reads them directly.

The cadvisor container is passed `-listen_ip` and `-port={{ cs_ports.cadvisor }}`
so the address and port the metrics host scrapes come from the role variable and
the ports contract rather than from cadvisor's compiled-in defaults.
