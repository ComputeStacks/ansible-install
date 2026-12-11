# Fleet CA ceremony

The fleet channel (controller gateway, node enrollment, mTLS) rests on a small
certificate authority hierarchy that this repository never creates for you. You
run the ceremony once per environment, by hand, with the `cs-gateway ca`
commands shipped with cs-agent (3.8.0 and later). Afterwards
[`roles/fleet_gateway`](../roles/fleet_gateway/README.md) consumes the result.

```
root CA              offline, 20 years, signs only the two intermediates
 |- Node Identity CA   online on the controller, 5 years, signs node identity certificates
 `- Docker API CA      online on the controller, 5 years, signs dockerd and docker client certificates
```

The root key never touches the controller. Only the public `root.pem` leaves the
ceremony: it is what every node trusts.

Keep one root per environment. A root from one environment must never sign for
another.

## What you need

* A machine that is offline while it holds the root key (a laptop that has
  never joined your network is enough), with the `cs-gateway` binary. The
  release archive `cs-gateway_<version>_<os>_<arch>` contains it; the container
  image `ghcr.io/computestacks/fleet-gateway:<version>` has it as its
  entrypoint, so `docker run --rm -it -v "$PWD:/w" ghcr.io/computestacks/fleet-gateway:<version> ca ...`
  works too.
* Encrypted removable media for the root key, and a password manager for the
  root passphrase. Do not keep the root key and its passphrase in the same place.
* Shell access to the controller, and a second passphrase for the intermediates
  (the online passphrase). Use a different value from the root passphrase.

Every `ca` command reads its passphrase from the environment
(`CS_CA_PASSPHRASE` for the root, `FLEET_CA_PASSPHRASE` for the intermediates)
or prompts for it. Prefer the prompt; an environment variable lands in shell
history if you type it inline.

## 1. Create the root (offline machine)

```sh
cs-gateway ca init-root --out ./root --cn "Example Fleet Root CA"
```

This writes `root/root.pem` (public) and `root/root.key.age` (the key,
encrypted with the passphrase). Note the sha256 fingerprint it prints and keep
it with your records. Copy `root.key.age` to the encrypted media and store the
passphrase in the password manager. Keep `root.pem` anywhere convenient.

## 2. Create the two intermediates (controller)

On the controller, as root, in the directory the gateway will read
(`fleet_ca_dir`, default `/etc/computestacks/fleet-ca`, mode 0700):

```sh
cs-gateway ca new-intermediate --kind node   --out /etc/computestacks/fleet-ca
cs-gateway ca new-intermediate --kind docker --out /etc/computestacks/fleet-ca
```

Use the online passphrase when prompted, both times. Each command writes
`<kind>-ca.key.age` (the encrypted key, which stays on the controller) and
`<kind>-ca.csr`. Copy the two `.csr` files to the offline machine.

## 3. Sign them (offline machine)

```sh
cs-gateway ca sign-intermediate --root-dir ./root --csr node-ca.csr   --kind node   --out node-ca.pem
cs-gateway ca sign-intermediate --root-dir ./root --csr docker-ca.csr --kind docker --out docker-ca.pem
```

`--root-dir` must hold `root.pem` and `root.key.age` (mount the media). The
default validity is 5 years (`--years`). Carry `node-ca.pem`, `docker-ca.pem`
and `root.pem` back to the controller, into `fleet_ca_dir`. Then put the root
key media away.

## 4. Install and verify (controller)

The directory must now hold exactly: `root.pem`, `node-ca.pem`,
`node-ca.key.age`, `docker-ca.pem`, `docker-ca.key.age`.

```sh
cs-gateway ca verify --dir /etc/computestacks/fleet-ca
```

It checks that both intermediates chain to the root and that their keys decrypt
with the passphrase. It prints each certificate's expiry.

Set the online passphrase as the inventory secret `fleet_ca_passphrase`
(an ansible-vault encrypted value; never in plain inventory) and enable the
gateway with `fleet_gateway_enabled: true`. The role writes it to the gateway's
0600 environment file. Without the five files the role installs everything but
refuses to start the gateway and tells you to run this ceremony.

## Renewing an intermediate

An intermediate expires after 5 years (the root after 20). Plan the renewal
well before expiry, with a calendar reminder: the controller's alerts cover
node and docker certificates, not the intermediates themselves, and
`cs-gateway ca verify` is the quickest way to read the expiry dates.

The gateway trusts only the Node Identity CA certificate it has on disk, so
replacing it with a certificate over a new key invalidates every identity that
the old one signed. Treat a node-identity rotation like a fleet-wide
re-enrollment:

1. Run steps 2 to 4 for the one kind you are rotating (the new key replaces the
   old files; keep the old ones until you have verified the new).
2. Restart the gateway (`systemctl restart computestacks-gateway`).
3. Re-enroll every node, starting with a small batch: see
   [fleet-rollout.md](fleet-rollout.md#rolling-back-a-step) and
   `playbooks/fleet-reenroll.yml`, which ships the new `root.pem` to each node
   before it enrolls (the gateway must already run with the new CA).

A Docker API CA rotation is not gentler. As soon as the gateway restarts with
the new CA it reissues the controller's docker client certificate under it,
while each dockerd keeps trusting only the old CA until its agent renews the
server certificate (which happens only within 30 days of expiry). The
controller would lose Docker access to every node with agent-managed docker
certificates. Move those nodes off the Docker API CA first:

1. For each node with "Docker certs by agent" on: turn it off and roll the node
   back to Vault certificates ([fleet-rollout.md](fleet-rollout.md#rolling-back-a-step),
   `docker_tls_force_vault`). Wait until the node page shows the Vault issuer.
2. Run steps 2 to 4 for the docker kind and restart the gateway.
3. Turn "Docker certs by agent" back on node by node, as in the rollout; each
   agent moves its dockerd to the new CA with one restart.

Rotating the root is a new ceremony: every node needs the new `root.pem`
(`fleet-reenroll.yml` and `cs_agent` distribute it) and every certificate is
reissued. Do it only when
the root key is lost or compromised.

## If an intermediate key is compromised

Assume everything it signed is untrusted.

1. Stop the gateway (`systemctl stop computestacks-gateway`), so no new
   certificate is issued.
2. For the Node Identity CA: nothing it signed can be trusted, and the old
   certificate must leave the gateway's trust pool. Create a new intermediate
   (steps 2 to 4, with a new key and a new passphrase), replace the files and
   restart the gateway. Old node certificates stop validating.
3. Revoke every node's identity in the controller (node page, Fleet panel,
   Revoke identity, or `rake fleet:revoke[<hostname>]` per node) so no stale
   serial remains accepted anywhere, then re-enroll the nodes
   ([fleet-rollout.md](fleet-rollout.md)). Until they are re-enrolled, nodes on
   the `fleet` control transport lose their link; flip them back to
   `http_admin` first if that path is still open.
4. For the Docker API CA: roll every node with agent-managed docker
   certificates back to Vault first (`docker_tls_force_vault`, see the rollout
   runbook), then replace the CA as in "Renewing an intermediate" above and turn
   "Docker certs by agent" back on node by node.
5. Rotate the online passphrase (`fleet_ca_passphrase`) whenever it may have
   been exposed alongside the key.

A compromised root key means a new root: repeat the ceremony from step 1 and
re-enroll everything.

## Expiry monitoring

The controller raises a warning event when a node's identity certificate or
docker certificate has less than 7 days left, which is the signal that a
renewal has been failing. Re-enroll the node with
`ansible-playbook -i inventories/<env> playbooks/fleet-reenroll.yml --limit <node>`;
a normal `site.yml` or `maintain-nodes.yml` converge also re-enrolls a node
with under 7 days left. The controller does not alert on the intermediates or the root.
Record their expiry dates (`cs-gateway ca verify` prints them) wherever you
track certificate renewals.
