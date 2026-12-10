# fleet_gateway

Runs the fleet gateway (`cs-gateway`) on the controller: the mTLS endpoint
cs-agent nodes dial after `cs-agent enroll`, as a host-network container under
systemd. It never creates CA material.

| Runs in | Play | Hosts |
| --- | --- | --- |
| `site.yml` | "Controller infrastructure" (after `controller`) | `controller`, only when `fleet_gateway_enabled` |
| `add-region.yml`, `upgrade-docker.yml`, `unseal.yml`, `maintain-nodes.yml` | not run | — |

**Attach mode:** not run (the controller prep in `add-region.yml` only appends
`FLEET_SOCKET` to the portal environment). **Requires:** docker and the
controller's database schema (`controller` earlier in the same play), and the
fleet CA ceremony run on the controller.

## Purpose

Gated whole on `fleet_gateway_enabled` (default `false`,
`playbooks/group_vars/all/fleet.yml`). When enabled it installs

* `/etc/default/computestacks-gateway` (0600): `DATABASE_URL`, `FLEET_LISTEN`
  (`:<cs_ports.fleet_gateway>`), `FLEET_SERVER_NAMES` (the controller's
  `primary_ip`, `public_ip` and `fleet_gateway_extra_server_names`),
  `FLEET_CA_DIR`, `FLEET_CA_PASSPHRASE`, `FLEET_SOCKET`,
  `FLEET_DOCKER_CLIENT_DIR`, `FLEET_DOCKER_PACE`, `FLEET_LOG_LEVEL`;
* `{{ fleet_ca_dir }}` (0700), `{{ fleet_gateway_docker_client_dir }}` (0700) and,
  through a tmpfiles.d entry, `/run/computestacks/fleet` (0750, recreated at
  every boot; the portal mounts it at the same path);
* `computestacks-gateway.service`, which runs
  `ghcr.io/computestacks/fleet-gateway:<fleet_gateway_version>` with
  `--network=host` (no `-p`, so the firewall's input chain governs
  `fleet_gateway`), the env file and bind mounts for those three paths.

The pin is `fleet_gateway_version` in `versions.yml`. The nodes' side is
`roles/cs_agent` (`cs_agent_fleet_address`).

## The CA ceremony is not this role's job

The role asserts that `{{ fleet_ca_dir }}` holds `root.pem`, `node-ca.pem`,
`node-ca.key.age`, `docker-ca.pem` and `docker-ca.key.age`. When they are
missing it installs everything else, does **not** start the gateway, and
fails telling the operator to run the ceremony on the controller (documented
with cs-agent) and re-run. `fleet_ca_passphrase` (an inventory secret, never
generated here) must be set; the assert never prints it.

## Variables

| Variable | Default | Purpose |
| --- | --- | --- |
| `fleet_gateway_enabled` | `false` | Master switch (global). |
| `fleet_ca_passphrase` | none | Inventory secret unlocking the CA keys. Required when enabled. |
| `fleet_ca_dir` | `/etc/computestacks/fleet-ca` | CA material on the controller (global). |
| `fleet_socket_dir` / `fleet_socket` | `/run/computestacks/fleet` / `<dir>/gateway.sock` | Portal-to-gateway socket (global). |
| `fleet_gateway_image_repo` / `fleet_gateway_version` | versions.yml | Image pin. |
| `fleet_gateway_extra_server_names` | `[]` | Extra DNS names nodes dial. |
| `fleet_gateway_docker_client_dir` | `/etc/computestacks/certificates/docker/fleet` | Where the gateway writes the portal's docker client certificate. |
| `fleet_gateway_docker_pace` | `10m` | Pace of docker certificate migration across nodes. |
| `fleet_gateway_log_level` | `info` | |

## Related

With the gateway on, `roles/vault` writes the controller's docker `ca.pem` as
a Vault-plus-fleet root bundle, `roles/firewall` accepts the port from every
node, and `docs/control-plane.md` rows 20 and 21 describe the legs.
