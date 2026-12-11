# Fleet channel rollout

Moving a node from the legacy control path (`http_admin`: the controller calls
the agent's admin HTTP API) to the fleet channel (`fleet`: the agent holds an
outbound mTLS stream to the controller's gateway) is done one node at a time,
and every step can be undone. Nothing in the provisioner flips a node for you;
the flip is a controller admin action. The role details are in
[`roles/fleet_gateway`](../roles/fleet_gateway/README.md),
[`roles/cs_agent`](../roles/cs_agent/README.md) and
[`roles/docker_tls`](../roles/docker_tls/README.md); the CA is created with
[fleet-ca.md](fleet-ca.md).

## Prerequisites

* A controller release that includes the fleet feature. Until a node is
  flipped, the release changes nothing for it.
* The CA ceremony done ([fleet-ca.md](fleet-ca.md)) and `fleet_gateway_enabled:
  true` run through `site.yml`, with the gateway running and healthy
  (see [Checking the gateway](#checking-the-gateway)).
* cs-agent 3.8.0 or later on the node. Without a certificate the new agent
  behaves exactly like the old one.
* `cs_agent_fleet_address` set for the node (`<controller host>:7443`), so
  agent.yml gets its `fleet:` block and the fleet root.

## Per node

1. **Enroll.** Run `site.yml` or `maintain-nodes.yml` against the node: with
   `cs_agent_fleet_address` set and no valid certificate, `cs_agent` mints a
   one-time token on the controller and runs `cs-agent enroll`. (Manually: mint
   a token on the node page, Fleet panel, "Mint enrollment token", valid one
   hour; then `CS_ENROLL_TOKEN=... cs-agent enroll` on the node.)
2. **Check status.** The Fleet panel on the node page, or `rake fleet:status`
   on the controller, shows the control transport, whether the stream is
   connected, last seen, the agent's own dockerd check and the certificate
   expiry dates. Proceed when the stream is connected and the docker check is
   true. The node is still on `http_admin`.
3. **Flip to `fleet`.** Node page, Fleet panel, "Flip to fleet" (or
   `rake "fleet:flip[<hostname>,fleet]"`). The controller now reaches the agent
   through the gateway. Do one node first and watch it.
4. **Soak about 7 days.** Leave it on `fleet` and watch for the alerts below.
   Optionally close the old path on this node afterwards: set
   `cs_agent_admin_http: false` in this node's `host_vars` (per node, never a
   group) and converge it. That renders an empty `metadata.admin_token_hash`.
   The run first asks the controller for the node's transport and stream and
   refuses, changing nothing, unless the node is on `fleet` with a fresh
   stream; re-run once it is.
5. **Docker certificates by agent (optional, per node).** Node page, "Docker
   certs by agent" on (or `rake "fleet:docker_certs[<hostname>,on]"`). The agent
   then renews dockerd's TLS certificates itself. When a new certificate
   needs loading the agent restarts dockerd, and only if all of these hold:
   dockerd `live-restore` is enabled (otherwise it refuses and logs why),
   the node is quiet (no maintenance hold or pending work), and at least 24
   hours have passed since its last restart. Afterwards it compares the running
   containers with the list from before the restart and reports a mismatch
   (`dockerd restart after cert swap not verified` event). Make sure
   `live-restore` is set in `daemon.json` before turning this on.
   Issuance is also paced across the fleet by the gateway (one per
   `fleet_gateway_docker_pace`, default 10 minutes).
6. **Next node.** Repeat from step 1, in small batches once the first node has
   behaved.

## Rolling back a step

| Step | Rollback |
| --- | --- |
| Flipped to `fleet` | Flip back to `http_admin` (node page, or `rake "fleet:flip[<hostname>,http_admin]"`). The controller first probes the old path and refuses if it is closed, so a node whose admin HTTP was turned off (`cs_agent_admin_http: false`) must have it re-enabled by `site.yml`/`maintain-nodes.yml` first. |
| Docker certs by agent | Turn "Docker certs by agent" off, then re-run `maintain-nodes.yml` with `-e docker_tls_force_vault=true`: `docker_tls` otherwise leaves agent-issued certificates alone. This re-issues the certificates from Vault; a restart of dockerd follows the usual `docker_tls` handling. |
| Enrollment (lost or suspect key, rebuilt CA) | Revoke the identity (node page, "Revoke identity", or `rake "fleet:revoke[<hostname>]"`) and re-enroll with `ansible-playbook -i inventories/<env> playbooks/fleet-reenroll.yml --limit <node>`. Re-enrolling ships the controller's current `root.pem` first and revokes the node's previous identity certificates. After a CA rebuild the gateway must already run with the new CA. |

## Alerts

* **`<node> agent link down`**: the node is on `fleet` but its stream is stale,
  and the controller's own Docker ping to the node still answers. The node
  is up; only the agent link is down. It does not count as a failure,
  mark the node offline or evacuate anything. Check the agent
  (`journalctl -u cs-agent`) and its route to the gateway.
* **`fleet gateway down`**: the gateway's heartbeat is stale. The controller
  stops trusting stream state and falls back to the Docker ping for fleet
  nodes, so nodes are judged on the old evidence. Nothing is marked offline or
  evacuated because of the gateway alone. Fix the gateway.
* Also raised as warnings: an identity or docker certificate with under 7 days
  left, and a node whose stream has been down more than 10 minutes. For the
  certificate warning, re-enroll the node:
  `ansible-playbook -i inventories/<env> playbooks/fleet-reenroll.yml --limit <node>`
  (no maintenance hold, no OS updates). A normal `site.yml` or
  `maintain-nodes.yml` converge also re-enrolls a node with under 7 days left.

## Checking the gateway

The gateway runs on the controller as `computestacks-gateway.service`.

```sh
systemctl status computestacks-gateway
journalctl -u computestacks-gateway --since "1 hour ago"
curl --unix-socket /run/computestacks/fleet/gateway.sock http://gateway/healthz
```

`/healthz` answers 200 when healthy. Run the curl as root (the socket directory
is mode 0750). `rake fleet:status` ends with `gateway: alive` or
`gateway: DOWN or never started`.
