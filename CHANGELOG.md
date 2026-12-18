# Changelog

## December 18, 2026

* **Prometheus drops backup containers' network series.** Backup
  containers share the host's network namespace, so cAdvisor reported
  every host interface for each one, about 900 series per container.
  The nightly backups created millions of short-lived series and could
  run Prometheus out of memory. The cadvisor job now drops
  `container_network_*` for `com.computestacks.role=backup`; their CPU,
  memory and disk series stay. A converge restarts Prometheus.

## December 17, 2026

* **cAdvisor exports per-container stall time (PSI).** `pressure` joins
  the default `node_observability_cadvisor_metrics`, adding
  `container_pressure_{cpu,memory,io}_{waiting,stalled}_seconds_total`: six
  series per container, about 8% more. Memory stall time shows sites slowed
  by reclaim that never hit their memory limit. A converge re-renders the
  unit and restarts cAdvisor.
* **The container dashboard shows memory pressure and health.** New panels:
  containers at their memory limit (memory.max events, which slow a
  container without killing it), memory stall time, page-cache refaults
  and major page faults; new overview stats count containers that reached
  their limit and containers whose healthcheck reports unhealthy. The
  container starts panel now counts starts it used to miss, and its last
  10 minutes stay empty until the data arrives. Re-import
  `dashboards/computestacks-containers.json`.

## December 11, 2026

* **A Grafana dashboard for containers ships in `dashboards/`.** Import
  `computestacks-containers.json` into Grafana 11.1 or newer and pick the
  Prometheus datasource: it shows a fleet overview, a leaderboard sorted by
  memory use against the limit, OOM kills, CPU throttling and container starts, and
  per-container CPU, memory, network and disk I/O, filtered by region, node,
  deployment, service and container. Its writable-layer row reads cs-agent's
  `cs_container_writable_*` metrics where they are exported. This repo still
  deploys no Grafana.
* **cAdvisor exports only the metric groups in use.** The unit now passes
  `-docker_only=true`, `-housekeeping_interval=10s`,
  `-max_housekeeping_interval=15s` and `-enable_metrics=cpu,memory,network,diskIO,oom_event`
  (`node_observability_cadvisor_metrics`, `..._housekeeping_interval`,
  `..._max_housekeeping_interval`), which cuts its CPU, memory and series
  count sharply. A converge re-renders the unit and restarts cAdvisor. The
  `disk` group is off because Docker's containerd image store gives it no
  per-container filesystem usage; add `disk` to the list on an overlay2 host.
  An unknown group is refused in preflight and before the unit is rendered.
* **Prometheus scrapes cAdvisor every 15 s.** `metrics_cadvisor_scrape_interval`
  (default `15s`) sets the cadvisor job's `scrape_interval`; other jobs keep
  the global 10 s. This applies to a metrics host this repo configures; a
  Prometheus built otherwise needs the same `scrape_interval` on its cadvisor job
  by hand.
* **cs-agent and fleet gateway 3.8.1.** `fleet_gateway_version` is 3.8.1; nodes
  pick up cs-agent 3.8.1 from the apt `stable` suite on their next converge.
  The patch restores the agent's admin `GET` for its databases, which the
  controller still reads.

## December 10, 2026

* **Closing the old admin path is guarded.** A run with
  `cs_agent_admin_http: false` that would blank a node's admin token hash
  (or render a new node without one) first asks the controller, and refuses,
  changing nothing, unless the node is on the `fleet` transport with a fresh
  stream. Set it per node in `host_vars`. Nodes already closed are not
  queried.
* **`--tags enroll` no longer blanks the admin token hash.** The tag did not
  reach the tasks that read the current hash and fetch it from the
  controller, so a `--tags enroll` run rendered `agent.yml` with an empty
  `metadata.admin_token_hash` on an admin-HTTP node, locking the controller
  out. Those tasks (and the fleet enrollment) now run under the tag.
* **Fleet certificate renewal window is 7 days.** `cs_agent_fleet_renew_seconds`
  is 604800 (was one day), matching the controller's 7-day warning, so a
  converge re-enrolls a node only once cs-agent's own renewal has failed.
* **`fleet-reenroll.yml` ships the fleet root first.** It copies the
  controller's current `root.pem` to the node before enrolling, so a rebuilt CA
  reaches the node before `cs-agent enroll` dials the gateway.
* **`cstacks gateway-status`, `gateway-logs` and `gateway-tail-logs`** show the
  fleet gateway's systemd unit and its journal. They only read; the gateway
  stays managed by `fleet_gateway`. Bash completion and `cstacks help` list
  them.
* **Fleet channel provisioning (cs-agent 3.8.0, Phase 4).** New role
  `fleet_gateway` runs the controller-side gateway; off by default
  (`fleet_gateway_enabled`), so nothing changes until you turn it on. It needs
  the inventory secret `fleet_ca_passphrase` and the CA ceremony run on the
  controller first (the role stops and says so; it never creates CA material).
  Port `fleet_gateway` 7443 is opened on the controller for every node, the
  portal gets `FLEET_SOCKET` and the socket directory, and the controller's
  docker `ca.pem` becomes a Vault-plus-fleet root bundle.
* **Nodes enroll with `cs_agent_fleet_address`.** Set it (`<host>:7443`) and
  `cs_agent` writes agent.yml's `fleet:` block, ships the fleet root to
  `/etc/computestacks/fleet/root.pem` and enrolls the node when it has no
  valid certificate. `playbooks/fleet-reenroll.yml` is the break-glass
  re-enroll. Vault, Tailscale and the old admin path stay in place.
* **Closing the old admin path, per node.** `cs_agent_admin_http: false`
  renders an empty `metadata.admin_token_hash`; maintain-nodes' immutable-key
  guard allows exactly that change.
* **Runbooks:** `docs/fleet-ca.md` (CA ceremony, rotation, compromise) and
  `docs/fleet-rollout.md` (per-node rollout, rollback, alerts).
* **`docker_tls` leaves agent-managed certificates alone**: no issuance when
  `/etc/docker/certs/ca.crt` is the `ComputeStacks Docker API CA`. Rollback:
  `-e docker_tls_force_vault=true`.

## December 7, 2026

* **cs-agent is no longer pinned.** `cs_agent_apt_version` is now `""` in
  `versions.yml`, and the `cs_agent` role installs the newest cs-agent in the
  apt repository: a new release reaches nodes on the next `site.yml` or
  `maintain-nodes.yml` run (on live nodes, inside the maintenance hold as
  before) with no provisioner change. The package stays held, so nothing else
  upgrades it. Set `cs_agent_apt_version` to a version to hold or roll back
  the fleet; maintain-nodes still refuses a pin below what is installed.

## December 6, 2026

* **cs-agent 3.7.1.** Patch release, no migrations: backup archive names are
  now shell-quoted in the borg commands the agent runs (security; upgrading is
  recommended), and two spurious backup failures are fixed
  (`Archive.AlreadyExists` on same-second names, `BackupFileNotFoundError` on
  volumes being written to).

## November 27, 2026

* **Optional off-node backup of cs-agent's SQLite databases** (cs-agent
  3.7.0+). Set `cs_agent_store_backup_enabled: true` and
  `cs_agent_store_backup_recipients` (age public keys) to have each node
  encrypt and upload `control.db` and its project databases to S3. Unset S3
  settings fall back to the backup export's (`cs_agent_s3_export_*`), so
  with export configured nothing else is needed. Preflight rejects a missing
  recipient, bucket or credential. Off by default; see
  roles/cs_agent/README.md, "Off-node SQLite backup".

* **The provisioner no longer installs PowerDNS or creates DNS records.** It
  seeds no controller DNS driver or zones, and `roles/powerdns` is gone. You
  publish, at your own DNS host, for each az's load balancer domain: A/AAAA to
  the load balancer and `*.<domain> CNAME <domain>`; preflight and validate
  check that they resolve publicly (docs/install.md §3). The controller keeps
  any DNS driver and zones it already has; ComputeStacks will remove PowerDNS
  and the zone editor in a later release.

  **Existing environments:** preflight now fails while the inventory has hosts
  in a `nameservers`, `ns_primary` or `ns_followers` group. Delete the group.
  Those hosts keep running untouched and unmanaged (this repository no longer
  firewalls or monitors them); decommission them by hand. Leftover
  `dns_driver`, `pdns_*` and `powerdns_*` variables only warn. For
  `add-region.yml`, create the new az's records by hand before the run, on
  your old nameservers if you still use them.

* **The acme.sh `nsupdate` and `pdns` DNS-01 providers are removed** from
  `acme_web`. Preflight fails if `acme_challenge_method` is one of them; pick
  another provider or HTTP-01 (docs/acme-providers.md). Other providers and
  HTTP-01 are unchanged.

* **Controller 9.9 issues the load balancer certificates, and the provisioner
  seeds its DNS settings.** The pin moves to 9.9. The controller orders each
  load balancer's `<domain>` and `*.<domain>` certificate itself (lego,
  DNS-01) with a credential you set in the inventory:
  `cs_lb_acme_dns_provider` (lego provider code), `cs_lb_acme_dns_env`
  (vaulted environment variables of that provider) and, optionally,
  `cs_lb_acme_dns_alias_zone`. They are seeded as `le_dns_provider`,
  `le_dns_provider_secret` and `le_dns_alias_zone` while unconfigured on the
  controller, along with the ACME contact `acme_email` (`cs_lb_acme_email`,
  default `cs_admin_email`; Let's Encrypt refuses the controller's
  placeholder address), and new load balancers get `le: true` when a provider is set.
  Preflight checks the settings; `roles/validate` reports each az's certificate
  state and warns about a blank provider, an inventory/controller mismatch and
  a wrong or leftover `_acme-challenge` CNAME. The self-signed certificate
  keeps serving until the ACME one is active. docs/lb-certificates.md has the
  details.

  **Upgrading an existing environment to 9.9:** the controller no longer
  validates load balancer certificates through its own PowerDNS, so they are
  not issued or renewed until `le_dns_provider` is set. In order: create any
  alias-zone `_acme-challenge` CNAMEs; set the inventory variables and re-run
  `site.yml` (it seeds them while unconfigured) or set them in the controller
  admin; clear or replace an old `le_dns_alias_zone` left from the PowerDNS
  setup (it is now a zone at your DNS provider; validate warns when the
  controller has one and the inventory does not); then turn on `le` for each
  existing load balancer in the controller admin (saving it orders the
  certificate), because the seed does not change existing rows and load
  balancers seeded earlier have `le` off. `rake "lets_encrypt:issue_lb[<id>]"`
  (or `[all]`) only re-triggers issuance for load balancers that already have
  `le` on.

  **Public resolution check now always runs.** Preflight's `app_domain_dns`
  check and validate's `lb_domain_public` check no longer depend on
  `dns_driver`, so they also run for environments that used `dns_driver: none`
  or split-horizon DNS. Skip them with `preflight_check_app_domain_dns: false`
  and `validate_skip: [lb_domain_public]`.

## November 25, 2026

* **cs-agent 3.7.0** (was 3.6.0): a systemd watchdog restarts an agent
  whose task or firewall loop hangs, a crash-looping agent keeps retrying
  instead of ending up `failed`, and an optional encrypted off-node backup of
  the agent's SQLite databases (off by default; see the cs-agent CHANGELOG).
  New nodes install it, and `make maintain-nodes` upgrades live nodes to it
  inside the hold.

* **cs-agent 3.6.0** (was 3.5.0): changelog pages carry the node's
  `control.db` `instance_id`, so the controller resets its cursor when a
  node's database is replaced, and backups that start in the same second no
  longer collide on the container name (see the cs-agent CHANGELOG). New
  nodes install it, and `make maintain-nodes` upgrades live nodes to it
  inside the hold.

* **A shared tmux configuration on every host.** `/etc/tmux.conf` turns on
  the mouse, 50 000 lines of scrollback and drag-to-copy into your local
  clipboard over SSH (OSC 52; your terminal must allow it, as Windows
  Terminal, iTerm2 and most modern terminals do), with the hostname in the
  status bar. No plugins. Your own `~/.tmux.conf` still applies on top; set
  `common_tmux_config: false` to skip it.

* **The seed re-checks a load balancer's domain after adding its IPv6
  address, and says how far a two-step attach got.** The controller checked
  the domain when the apply saved the load balancer, which could be before
  the seed added its `public_ipv6`, leaving it INVALID for an address it
  holds. The seed now runs that check again, synchronously, for each load
  balancer it just added an address to, and prints
  a `VALIDATE|<az>|<yes, no or error>|...` line; a `no` or `error` is reported with the
  remedy, never a failure. With `controller_seed_lb_le: true` that check may
  order a Let's Encrypt certificate. Phase 2 of a two-step attach now prints
  `controller_seed_applying_sha256=<hex>` before the apply and
  `controller_seed_applied_sha256=<hex>` once everything has committed, and
  a failure after the apply started says the seed may have partly applied
  (do not attach again; fix the cause and run validation) instead of
  "nothing was written". The validate play's INVALID remedy now points at
  the admin UI's "Validate Domain" button: saving an unchanged domain
  re-checks nothing.

* **A new host gets its OS updates on its first build.** `site.yml` and
  `add-region.yml` now run one full package upgrade (docker stays held)
  before the reboot check, so a fresh host no longer needs a separate
  `apt upgrade` by hand. Hosts that were already built, live nodes and
  `maintain-nodes` are never upgraded by it; set
  `common_initial_upgrade: false` to skip it.

* **Docker 29.10.1.** The pins move to docker-ce 29.10.1, containerd.io
  2.4.2 and buildx 0.39.1, for containerd's image-pull fixes (including a
  crafted-layer disk exhaustion), a dockerd hang under API load, a fluentd
  log-driver panic and a `docker cp` read-only bind-mount escape. New nodes
  install it; live nodes take it with `make upgrade-docker ENV=<env>` in a
  maintenance window.
  New builds no longer install `docker-compose-plugin`: nothing uses it,
  and it came in unpinned and never held (docker-ce-cli recommends it, so
  an apt pin at priority -1 keeps it out). Existing hosts keep theirs.

* **maintain-nodes reads each node's agent token hash from the controller
  once less.** The converge reuses the hash the pre-hold check read moments
  before, saving one `cstacks runner` call (about 20 s) per node. The
  fleet-wide preflight and the per-node pre-hold check still each read it.

## October 16, 2026

* **Node alerts name their node, and the disk-space alerts work.**
  HighCpuLoad aggregated with `by(instance)`, which dropped the `node`
  label, so the controller could never tell which node an alert was about;
  it now keeps every target label. OutOfDiskSpace and OutOfInodes matched
  only a `/rootfs` mountpoint that no node_exporter reports, so they never
  fired; they now watch `/` and `/var/lib/docker`. An existing metrics host
  picks this up only when the metrics role runs there (attach mode does not
  install alert rules). HighCpuLoad alerts get new fingerprints, so resolve
  the old node-less ones in the controller by hand.

* **maintain-nodes applies the pending OS updates live, inside the hold.**
  They used to be applied only when the run stopped a node's tenant
  containers for another reason, so on a node that needed no stop they were
  never applied. Now every node gets them after the converge and the agent
  wait, with its containers running and docker's packages held; needrestart
  is told not to restart services for that upgrade. OS updates still never
  stop containers on their own, but the stop decision is now taken after
  them: an update that asks for a reboot (typically a kernel) stops the
  containers and reboots the node in the same run. `--check` flags the
  updates that usually do (kernel, firmware, microcode, libc, dbus, PAM,
  systemd), but the run decides from `/var/run/reboot-required`. A run interrupted during the
  upgrade re-runs it on resume; if dpkg was left half-way, the run stops with
  the node held and says to run `dpkg --configure -a`. `upgrade-docker`
  stops as before; its OS upgrade now also runs async, so a dropped
  connection no longer kills dpkg part-way (the async ceiling is the lock
  wait plus 6 hours).

## October 15, 2026

* **cs-agent 3.5.0** (was 3.4.0): scheduled backups start at a per-project
  offset (up to 2 hours) instead of all at once, backups missed during
  maintenance mode are caught up, and backup/restore tasks on one volume no
  longer overlap (see the cs-agent CHANGELOG). New nodes install it, and
  `make maintain-nodes` upgrades live nodes to it inside the hold. The
  package is published after the release is built; until then
  `make check-pins` fails on it and nothing can install it.
* **Breaking: tailnet membership is `tailscale_enabled` alone, default
  false.** A host is on the tailnet only when `tailscale_enabled` is true for
  it; `tailscale_authkey` no longer turns tailscale on, and `site.yml`'s old
  default of `true` is gone. Preflight refuses a host that has a
  `tailscale_authkey` and no `tailscale_enabled`. **Fix:** add
  `tailscale_enabled: true` to `group_vars/all` to keep today's members (a
  host that already says `tailscale_enabled: false` stays off).
* **The tailscale auth key is for the first join only.** The tailscale role
  joins a member only while it is not logged in to the tailnet, with a
  short-lived `tailscale_authkey` given to that run; on a logged-in member it
  never runs `tailscale up` and needs no key. If a logged-in member's
  settings differ from the inventory's flags, the run stops before changing
  anything and prints the differing settings and the `tailscale set …` that
  fixes them. maintain-nodes needs no auth key: it refuses, before the hold,
  a member that is not logged in (maintenance never joins a node). A
  non-member is never touched, even with tailscale installed on it, and its
  firewall has no tailnet rules.
* **`make maintain-nodes`** (`playbooks/maintain-nodes.yml`) brings live
  nodes up to date one at a time inside a cs-agent maintenance hold, which
  it places itself (`cs-agent maintenance on --wait`) and releases. It
  converges the node-side roles (including the cs-agent upgrade) with
  containers running, and stops and restarts tenant containers only when
  docker drifts from its pins, docker must restart (a renewed docker TLS
  certificate), a reboot is pending, or `maintain_force_restart` is set; OS
  updates are applied only in that stopped window. Customer-impacting: run
  it in a maintenance window. `--check --diff` previews it without a hold.
  It refuses, before any hold, a run that would change a node's cs-agent
  identity or `backups_key`, downgrade cs-agent, or touch a tailnet member
  that is not logged in or whose settings differ from the inventory's flags.
  See docs/maintain-nodes.md.
* **Two-step attach.** `add-region.yml -e controller_seed_stop_after_preview=true`
  stops after the controller seed's DRY_RUN preview and prints its
  fingerprint; a second run with
  `-e controller_seed_expect_preview_sha256=<fingerprint>` applies only that
  preview (docs/attach-mode.md).
* **`backups_key` may be per node.** The docs no longer say every node must
  share the environment's passphrase; a node's passphrase must never change
  once it has backups.
* **Fix:** an upgrade-docker (or maintain-nodes) run interrupted between
  releasing docker's apt holds and re-holding them no longer lets the resumed
  run's OS upgrade move docker past its pins; the holds are re-applied before
  every OS upgrade.
* upgrade-docker's state file records which playbook owns it; upgrade-docker
  and maintain-nodes refuse to resume each other's run.
* upgrade-docker and maintain-nodes retry `cs-agent maintenance on` up to 3
  times, 30s apart, when it placed no hold because the controller had not
  polled the agent with maintenance support yet (common right after an agent
  restart). Every other outcome fails as before.
* **Backup servers' sshd is sized for the nodes' backup sweep.** Every
  node fires its due backups on the same schedule (`@hourly` by default)
  with 4 borg sessions each, and stock sshd (`MaxStartups 10:30:100`) drops
  new connections at random past 10 unauthenticated handshakes, failing
  backups. `backup_server` now writes
  `/etc/ssh/sshd_config.d/40-computestacks-backup.conf` with `MaxStartups`
  sized from the nodes in the server's site (never lowered by a run; raise it
  with `backup_server_sshd_max_startups_min`), `LoginGraceTime 30` and, on
  OpenSSH 9.8 and later,
  the nodes' addresses in `PerSourcePenaltyExemptList`, and reloads sshd. An
  `existing_env` backup server is left alone unless
  `backup_server_sshd_manage: true`, which then requires a size and
  `backup_server_sshd_penalty_exempt_extra`; see
  `roles/backup_server/README.md`.
* **`firewall_allow_ssh_from` no longer cuts a backup server off from its
  nodes.** On a backup server it now also accepts ssh from every node.
  Before, a narrowed list had to name every node by hand, or their backups
  failed.
* **`site.yml` and `add-region.yml` end with a "lock down ssh" TODO** naming
  every host whose firewall still accepts ssh from anywhere
  (`firewall_allow_ssh_from` unset). Narrow it and run `make lock-ssh`; see
  the README's "Restricting ssh".
* **`make lock-ssh ENV=<env>` locks ssh down as its own step.** It runs
  `playbooks/firewall.yml` and refuses any host whose
  `firewall_allow_ssh_from` is empty, then checks the controller's root ssh
  to the nodes and the registry and the nodes' borg ssh to the backup
  server. Preview it with `ARGS='--check --diff'`.
* **With `firewall_allow_ssh_from` set, nodes and the registry accept ssh
  from the controller** without its being listed, as a backup server
  already accepts its nodes. The list now only needs the machines you run
  ansible from.
* **A run is refused, before anything changes, if a host's narrowed ssh
  list does not cover the address the run reaches it from** (read on the
  host, so NAT and bastions count). Every playbook checks it, including
  `upgrade-docker.yml`. For one deliberate run from an uncovered address,
  `make lock-ssh ARGS='-e firewall_ssh_allow_this_run=true'` allows it for
  `firewall_ssh_run_allow_timeout` (1h) instead; only `firewall.yml` honors
  that.
* **Every firewall apply rolls itself back unless ansible can reconnect.**
  The new table is applied with a restore scheduled
  `firewall_rollback_seconds` (180) out, cancelled only once a fresh ssh
  connection has come back through it; a host that does not come back
  restores its previous table by itself and the run fails naming it. A table
  is now applied when it differs from the last one applied and verified
  (`/var/lib/cs-firewall/applied.sha256`), so the first run after this
  change re-applies every host's table once, through the same check. A host
  whose firewall is not running (`cs-firewall` stopped, or its table gone
  from the kernel) has it applied again. A run is refused, before anything
  changes, while a rollback an earlier run scheduled is still pending on a
  host.

## October 14, 2026

* **`make deps` reinstalls galaxy roles** (`--force`), so a changed pin
  in `requirements.yml` actually lands; before, an installed role was kept
  at its old version.
* **geerlingguy.docker 8.0.0 and ansible.posix 2.2.2** (were 7.4.7 and
  1.6.2); run `make deps`. The docker role now writes its source as deb822
  (`/etc/apt/sources.list.d/docker.sources`) and deletes the `docker.list`
  7.x wrote, on the next converge of each docker host (a live node whose
  docker is deferred keeps its `docker.list` until then). The
  `docker_apt_repository` override no longer exists; the commented example
  in `group_vars/all/main.yml` is now `docker_add_repo: false`. ansible.posix
  2.2.1 fixed a symlink privilege escalation in `authorized_key`.
* **The cs-agent apt source is a deb822 file**,
  `/etc/apt/sources.list.d/computestacks.sources`. The next converge of a
  node deletes the old `computestacks.list`, so the repository is never
  listed twice; the signing key stays at
  `/etc/apt/keyrings/computestacks.gpg`.
* **Facts are read through `ansible_facts`** rather than the top-level
  `ansible_*` variables ansible-core is deprecating, in preflight and
  node_kernel. No behavior change.
* **An unreachable host now stops the run, before anything is changed.**
  Every playbook first pings each host it targets and fails, naming every
  host that did not answer with its address, port and ssh's error. Until
  now ansible dropped such a host and carried on, skipping every later play
  that targeted it, and failed much later somewhere unrelated. After that,
  any host that fails or becomes unreachable stops every host
  (`any_errors_fatal = True` in `ansible.cfg`) instead of being left behind;
  the validate plays still report every host. If you run ansible with your
  own `ansible.cfg`, copy the setting.
* **`make firewall ENV=<env>` applies a firewall change on its own**
  (`playbooks/firewall.yml`). After editing `firewall_allow_ssh_from`, a
  host's `ssh_port`, extra allowed addresses or a peer's address, it checks
  every targeted host is reachable, runs preflight's inventory checks and re-renders each host's firewall exactly as
  `site.yml` or `add-region.yml` would, without the rest of the converge.
  Existing shared hosts in an attach inventory still only receive node address
  appends. `--limit` and `--check --diff` are supported. The README's
  "Changing the firewall" covers restricting ssh without locking yourself out
  and moving sshd to another port.
* **IPv6 router advertisements now survive a reboot on netplan nodes.**
  systemd-networkd resets the kernel's `accept_ra` to 0 on links it manages,
  so the `accept_ra = 2` sysctl on `uplink_interface` was undone at boot.
  Where networkd manages the uplink, `node_kernel` now writes an
  `IPv6AcceptRA=yes` drop-in next to the uplink's `.network` file
  (`/etc/systemd/network/<file>.network.d/60-cs-node-accept-ra.conf`),
  removes `/etc/sysctl.d/61-cs-node-ipv6.conf`, and runs `networkctl reload`.
  The operator's netplan YAML is not edited. Uplinks networkd does not manage
  keep the sysctl. An `uplink_interface` the host does not have now fails the
  node instead of writing a sysctl for it. The reload reconfigures the
  uplink and can briefly drop and re-learn its RA-derived IPv6 addresses
  and routes; on live nodes set `node_kernel_uplink_ra_reload: false` to
  have the drop-in take effect at the next reboot or networkd restart
  instead. The drop-in turns RAs on even where netplan says
  `accept-ra: false`; `node_kernel_uplink_accept_ra: false` turns the whole
  fix off for such uplinks.
* **Tailscale now installs from the `artis3n.tailscale` collection** (1.2.1,
  role `artis3n.tailscale.machine`) instead of the standalone galaxy role,
  whose deprecation task fails outright on ansible-core 2.19 and later. Run
  `make deps` after pulling; `galaxy_roles/artis3n.tailscale` is no longer
  used and can be deleted. The first converge replaces the old
  `/etc/apt/sources.list.d/tailscale.list` with the collection's deb822
  source (left in place, the two make apt refuse to update). Joined hosts are
  not re-authenticated, and every `tailscale_*` variable keeps its meaning.
* **`tailscale_access_only: true`** keeps a host or group on the tailnet for
  operator access only (Tailscale SSH needs `--ssh` in
  `tailscale_extra_args`): the controller dials its agent on `primary_ip`,
  prometheus scrapes it on `primary_ip`, its acme backend address is the
  controller's `primary_ip`, its agent binds `primary_ip:8500`, and its
  firewall accepts no control-plane traffic on `tailscale0` (UDP 41641 stays
  open). Default `false`, which is the existing behavior. Flipping it on an
  already-seeded host changes addresses the controller holds, so run that
  converge with `controller_seed_update_addresses: true` and no `--limit`.
* **New optional node var `public_ipv6`**, the az load balancer's public
  IPv6 address. When set, the seed adds it to that load balancer as a
  `public` address (a `cstacks runner` step after the apply, planned before
  it), and with `dns_driver: powerdns` it is published as the apex AAAA of
  `app_domain` under the same ownership rules as the A. The controller marks
  a load balancer's domain INVALID when any A or AAAA at its apex is not one
  of its public addresses, so set it on every node whose `app_domain` has an
  AAAA. Preflight requires one canonical IPv6 address (quote it in YAML) and
  warns about an apex AAAA no node sets; `validate` checks the published
  AAAA, and its `lb_domain` failure now says the rule covers AAAA records.
  Unset, nothing changes: an existing AAAA is left as it is.
* **Backup export to S3 is fully configurable.** Every `backups.export.*` key
  cs-agent reads now has an inventory variable (`cs_agent_s3_export_*`,
  defaulting to cs-agent's own values; credentials stay
  `s3_export_access_key` / `s3_export_secret_key` in the vaulted secrets), and
  they can be set per region or per node. Export is still off until
  `cs_agent_s3_export_bucket` is set — but once it is, preflight now fails the
  run on a missing region or key, a key left as the `CHANGEME` sample
  placeholder, a non-https endpoint, a bad number, or a
  `max_ttl_sec` that outlives the agent's 7-day task retention, where a
  missing key used to switch export off silently.
* **Load balancer records now default to a 4-hour TTL**
  (`powerdns_lb_record_ttl: 14400`, was 300). The next converge rewrites the
  TTL on existing A, wildcard CNAME and `_cs-lb` records; set the variable to
  keep the old value.
* **Ubuntu's login clutter is gone.** Only the ComputeStacks banner and
  Ubuntu's "System restart required" notice print at login; the help links,
  sysinfo, ads, ESM/Pro notices and update counts are diverted out of
  `/etc/update-motd.d` with `dpkg-divert`, so package upgrades (including
  unattended ones) cannot bring them back. `common_motd_keep` lists the
  Ubuntu fragments to leave running.
* **`ssh_port` is back as a per-host inventory var**, as in v1. A host whose
  sshd is not on 22 sets it, and the host's own firewall opens that port; the
  controller's Node rows, its ssh config (greenfield) and the
  `registry_ssh_port` setting carry it; nodes dial their backup server on the
  backup host's value; and `validate` checks on it. Until now port 22 was assumed everywhere, so a node
  with sshd elsewhere locked itself out when its firewall loaded. Moving sshd
  is still the operator's job, and `ansible_port` is set separately (the
  example inventory derives it from `ssh_port`). `backup_ssh_port` still
  overrides the backup port. Preflight fails a host whose `ansible_port`
  differs from its `ssh_port`.

***

## October 10, 2026

* **PostgreSQL 18** on the controller and the nameservers
  (`postgresql_version: 18`), matching the controller's schema and CI. It
  still comes from PGDG rather than the Ubuntu archive, so a later major can
  be adopted within the 26.04 LTS. An existing host on 17 needs a
  `pg_upgrade` before converging; the provisioner does not do one.

***

## October 9, 2026

* **Pins moved to controller 9.8, cs-agent 3.4.0 and docker 29.9.0**
  (containerd.io 2.4.1, buildx 0.38.0). `make upgrade-docker` needs exactly
  these controller and agent versions; an existing fleet takes the agent on
  its next `site.yml` run (before a maintenance window, since the install
  restarts the agent) and the docker bump through `make upgrade-docker`.
* **The preloaded SFTP bastion image is `cs-docker-bastion:v4`.** `v2` reads
  the metadata path that controller 9.6 removed and crash-loops on start;
  controller 9.8.1 makes the same change to its default.
* **Nodes now require a second, blank disk, named by `docker_data_device`.**
  Docker 29 keeps images and container layers in containerd's store under
  `/var/lib/containerd`, which landed on the root disk. A new role,
  `roles/node_storage`, runs before docker is installed: it formats the disk
  XFS with project quotas (only when it is provably blank), mounts it at
  `/var/lib/docker-data` by UUID, bind-mounts it over `/var/lib/docker` and
  `/var/lib/containerd`, and makes `docker.service` and `containerd.service`
  require those mounts. A re-run on a finished node changes nothing.
* **A disk the role would not touch stops the run before any host changes.**
  Preflight probes every new node and refuses — listing each node and why —
  a missing device, a partition or the root disk, a partition table, any other
  filesystem, a mount elsewhere, a blank disk on a node where docker already
  wrote to `/`, or our filesystem mounted without `prjquota`.
* **Nodes built before this change must be rebuilt.** They have no data disk,
  and `site.yml`, `add-region.yml`, `make upgrade-docker` (in its preflight,
  before any node is held) and `validate`'s new `storage` check all refuse
  them.

***

## October 7, 2026

* **Attach mode links the default user group to the new regions only.** The
  attach manifest sent `user_group: {link_regions: all}`, which linked the
  default group to every region on the controller — including any an operator
  had deliberately kept off it — and links are never removed. It now sends
  `link_regions: new` (`controller_seed_attach_link_regions`), which needs
  controller 9.7.10 or later; the controller prep play checks the running
  image before the database backup and stops if it is older.
* **`backup_ssh_port` describes a backup server whose sshd is not on port 22.**
  The node's borg SSH backend and `validate`'s borg check both used
  `cs_ports.ssh`, which the inventory cannot override; an existing backup
  server listening elsewhere was unreachable.
* **`make upgrade-docker ENV=<env>` upgrades docker on the nodes** —
  `playbooks/upgrade-docker.yml`, run in a scheduled maintenance window after
  bumping `docker_apt_packages`. One node at a time: hold it with
  `cs-agent maintenance on`, stop the running tenant containers, upgrade
  docker and the pending OS updates, reboot when one is required, start
  exactly what was running, release the hold. The first failure stops the
  run; re-running resumes (`LIMIT=<node>` for one node). Requires cs-agent
  >= 3.4.0 and controller >= 9.8.0. See `roles/node_upgrade/README.md`.
* **`site.yml` and `add-region.yml` no longer upgrade docker or reboot a live
  node** (one with tenant containers). A drifting docker pin or a pending
  reboot there is skipped with a warning pointing at `make upgrade-docker`.
  Nodes without tenants and every other host behave as before.
  `docs/contracts.md` rule 3 is amended accordingly.

***

## September 26, 2026

* **With `dns_driver: powerdns`, the provisioner writes each az's load
  balancer records itself.** `docs/install.md` used to tell operators to put
  the `<app_domain>` A and `*.<app_domain>` CNAME in the public parent, below
  the delegation of `cs_app_zone` — where they are never served — while
  preflight failed the run until they resolved. `roles/powerdns` now writes
  the pair into `cs_app_zone` on the primary nameserver right after the zone
  exists, with a `_cs-lb.<app_domain> TXT "owner=<node>"` ownership marker,
  and converges it on every run. A matching hand-made pair is adopted;
  anything else at those names fails the run before any write. `add-region.yml`
  writes the new az's records on the existing `ns_primary` the same way.
  Stale names are warned about, never deleted. Turn it off with
  `powerdns_manage_lb_records: false` on the nameservers.
* **Preflight checks the delegation instead of the records** when they are
  managed: the parent zone's own servers must refer `cs_app_zone` to exactly
  the bundled nameservers. `validate` checks the records on every nameserver
  (`dns`) and through public resolution (`lb_domain_public`). With any other
  DNS driver, preflight's public check for hand-made records is unchanged.
  An environment that sets `preflight_check_app_domain_dns: false` (split
  horizon, private test estates) now also needs `lb_domain_public` in
  `validate_skip`, or the run fails at the end.
* Per-az delegation stays manual: an `app_domain` that is its own zone on the
  bundled nameservers is skipped with a warning.

***

## September 9, 2026

* **Every availability zone gets its own load balancer domain.** `app_domain`
  is a new optional node host var: the name that az's load balancer answers
  on, and the CN of the wildcard certificate it serves. v1 had two variables
  for this and v2 collapsed them into one, so a single scalar was rendered
  into every az's load balancer — an estate whose nine regions each answer on
  a different name could not be expressed at all. `cs_app_zone` is unchanged
  and stays environment-wide: one parent tenant zone, one `pdnsutil
  create-zone`, one `dns.zones` entry, and every `app_domain` under it. An
  inventory that names no `app_domain` renders exactly the manifest it
  rendered before, byte for byte.
* **One self-signed wildcard per domain, generated once per domain.** The
  `creates:` guard used to sit on a path with no domain in it, so the first
  az to converge won the file and every other az was seeded with a
  certificate for the first az's name. The default domain keeps the legacy
  path deliberately — moving it would change the value the controller
  compares against and push a fresh certificate to every load balancer in the
  fleet on the next converge.
* **Attach mode generates the new region's certificate instead of reusing
  whatever sat at the legacy path.** `add-region.yml` runs
  `roles/controller` with `tasks_from: attach_prep`, which previously
  generated nothing: the seed then read the *existing* environment's pem and
  installed it as the new region's shared certificate while the manifest
  rendered the new region's own domain. Preflight now requires a new az to
  name an `app_domain` of its own, and to differ from `cs_app_zone`.
* **The seed refuses to rotate a certificate onto a load balancer whose
  domain it cannot change.** The apply writes a load balancer's
  `shared_certificate` on an existing row but only *reports* its `domain`, so
  a stale manifest would leave a live load balancer serving a certificate for
  a name it no longer answers on. The `DRY_RUN` preview runs on every path
  that can reach an existing row — attach mode, or a run with the address
  flag — and the run fails when it reports drift on a load balancer domain.
  `controller_seed_dry_run_first` governs only whether the preview is
  printed, and no longer disarms the check. Changing an existing load
  balancer's domain stays a controller-side, human-operated action.
* **`validate` closes the loop against reality.** A new `lb_domain` check
  reads back the controller's own asynchronous verdict — that the load
  balancer reached `domain_valid`, and that its domain matches its
  certificate's CN. A missing `*.<app_domain>` CNAME used to pass preflight,
  pass the seed, end the run green, and surface weeks later as one region
  with no working ingress. `docs/install.md` now spells out both records; the
  wildcard must be a **CNAME**, an A record fails.
* **The bootstrap manifest has a render harness** (`tests/manifest_render.yml`,
  run by `make check` against both shipped inventories). The single most
  consequential template in the tree could previously only be exercised
  against a live controller.
* `controller_wildcard_domain` and `controller_seed_lb_domain` are retired;
  an inventory that still sets either fails the run rather than being
  silently ignored.

***

## September 4, 2026

* **`site` — the physical facility a host lives in — is a first-class
  concept.** A provisioner-only one: the controller has no column for it and
  nothing about it is seeded. It decides which metrics host scrapes a node
  and which backup server that node writes to, which is the case no
  controller-side grouping expresses — two Locations can share one metrics
  server. One metrics host and at most one backup server per site.
* **Every per-site value resolves through the site maps, never a global.**
  The backup server was `groups['backup'] | first`, which in a two-site fleet
  handed every node whichever host sorted first: the node then SSHed at
  another site's server, failed on a key that was never installed there, and
  named the wrong host in the failure. The prometheus endpoint had the same
  shape through `cs_metrics_domain`, and so did the loki push URL.
* **The metrics nginx basic-auth username is per site too, not just the
  password.** A wrong username is a 401 indistinguishable from a wrong
  password, and a v1-built metrics host answers to whatever its own htpasswd
  holds.
* **One metric client and one log client per site**, matched by exact
  endpoint string; `file_sd` fragments and the metrics certificate are scoped
  the same way.
* **An inventory that never mentions `site` is unchanged.** Every host lands
  in the site called `default`, every map has one key, and every role
  resolves what it always did. `tests/fixtures/single-site` is that
  inventory, frozen as the regression baseline.
* `--limit region_*` works: a directory inventory is parsed alphabetically,
  so the constructed plugin's source file has to sort before the plugin
  config, and `make check` now regression-tests exactly that.
* Attach mode no longer rewrites an existing backup server's configuration,
  the v1 firewall append is anchored on the whole rule rather than the
  address, and `attach_prep` is guarded before it touches the controller.

***

## v2 — August 28, 2026

Ground-up rewrite. The previous tree is tagged `v1-final`; an environment
built by it keeps working and is extended with `playbooks/add-region.yml`
rather than converged onto this one.

* **Ubuntu 26.04 LTS** replaces Debian. Consul is gone from the whole stack,
  along with the consul PKI, the containerized backup agent, and the
  generated `bootstrap.rake`.
* **Multi-region is first class.** One inventory describes the whole
  install; `region`/`az` are node host vars, and shared-host config is
  rendered by iterating groups instead of indexing `[0]`. Templates read
  inventory vars only, never gathered facts, so `--limit` can no longer drop
  an untargeted region out of the prometheus configuration or the firewall.
* **Two playbooks:** `site.yml` for a whole environment, `add-region.yml` for
  a new region against an existing one — which writes to the existing shared
  hosts only additively (`docs/attach-mode.md`).
* **Controller seeding is a versioned manifest** applied by
  `rake bootstrap:apply`, replacing the generated rake task that had drifted
  from the application's models across three releases.
* **cs-agent v3.3.0** as a native deb, enrolled by reading the token hash
  controller-side.
* **PostgreSQL comes from PGDG, pinned at major 17** (`roles/postgres_repo`,
  on the controller and the nameservers). Ubuntu 26.04 defaults to 18 and
  carries no `postgresql-17`, and 17 is what the controller's schema is
  validated against; the role adds the repository and an apt preferences pin
  that also refuses the unversioned `postgresql*` metapackages outright, so a
  stray dependency cannot drag the fleet onto another major.
* **Every version is pinned** in `playbooks/group_vars/all/versions.yml`, and
  every role is convergent: a pin bump rolls out on the next run, and no role
  skips its work because a service already exists.
* **`SECRET_KEY_BASE` and `USER_AUTH_SECRET` are immutable inputs.** v1
  generated them when blank, which silently destroyed every encrypted column
  on a re-run against a wiped environment file. Preflight now fails instead.
* **nftables in a dedicated table**, never `flush ruleset` — v1's script
  destroyed docker's and the agent's rules on every reload, and appended
  duplicate rules on every converge.
* **Backups are SSH/borg only**; NFS is gone, the borg client and server are
  pinned to the same version, and the node authenticates as an unprivileged
  account with its own key.
* **Optional tailscale mesh** for control-plane traffic between regions, and
  optional Ubuntu Pro livepatch.
* **A `validate` role that checks the legs that fail silently**: the
  prometheus label contract, the datachannel latch, the controller's dial
  path to each agent, borg, root SSH, and the portal from the nodes.
* Secrets live in an ansible-vault file; nothing in the tree carries a real
  hostname, address or credential.

***

## December 3, 2025

* Update cadvisor, node backup agent, and docker daemon.
* Various updates and improvements to match current version of ComputeStacks.

## November 25, 2025

* Update for Debian 13
* Separete nameserver provisioning process

## May 21, 2024

* Various bug fixes.
* Update repositories and versions.
* Our node agent now runs in a container.

***

## Sept 21, 2023

* Docker installation on debian 12 seems to have issues with iptables/nftables. To resolve this, the docker role will now reboot after docker is installed, and then wait for the server to come back online before proceeding with the rest of the installation.
* Node agent now runs within a container
* Remove remnants of our CentOS days (selinux labels).

***

## July 6, 2023

**Significant Change: ComputeStacks has deprecated support for multi-node availability zones. This playbook now only installs a single node per-az.**

* Debian 12 Bookworm
* Added linux bridge networks for containers
* Removed calico
* Removed etcd
* Removed corosync and pacemaker
* Haproxy v2.8 is now used
* Full support for ipv6

***

## May 8, 2023

* Redis will now use the redis apt repo.
* Add script to ensure real IP is recovered on the controller when using Cloudflare.
* Various updates for v8.1.

***

## Apr 8, 2023

* Remove option to add ComputeStacks Support access. Can be manually added later.

***

## Apr 6, 2023

* Remove dnsmasq. No longer necessary.

***

## Mar 14, 2023

* Make SSH the default backup transport (previous was NFS).
