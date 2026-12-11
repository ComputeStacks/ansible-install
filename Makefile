# Thin wrapper around the same commands README.md and docs/install.md show.
# It saves typing; it does not hide anything. Every playbook target needs an
# inventory and there is no default one -- ENV names a directory under
# inventories/, and running against the wrong environment is not a mistake a
# convenience Makefile gets to make for you.
#
#   make deps
#   make site ENV=prod
#   make add-region ENV=prod
#   make upgrade-docker ENV=prod
#   make maintain-nodes ENV=prod
#   make firewall ENV=prod
#   make lock-ssh ENV=prod
#   make validate ENV=prod
#   make lint check
#
# ARGS passes anything else straight through:
#
#   make site ENV=prod ARGS='--check --diff'
#   make site ENV=prod ARGS='--vault-password-file ~/.vault-prod'

ANSIBLE_PLAYBOOK  ?= ansible-playbook
ANSIBLE_INVENTORY ?= ansible-inventory
ANSIBLE_GALAXY    ?= ansible-galaxy
ANSIBLE_LINT      ?= ansible-lint

# Vaulted secrets: prompt by default, override for a password file or a
# no-vault inventory (VAULT= on the command line).
VAULT ?= --ask-vault-pass
ARGS  ?=

# LIMIT is passed straight through as --limit. READ THIS BEFORE USING IT with
# a region_*/az_* pattern.
#
# Those groups are constructed from node host vars
# (inventories/<env>/zz_constructed.yml), so they contain NODES AND NOTHING
# ELSE. `--limit region_exm003` therefore removes the controller, the metrics
# host and the backup server from the run entirely, and every play that
# targets one of them runs against zero hosts. Ansible does not treat that as
# an error; it prints "skipping: no hosts matched" and carries on to the next
# play, so the run ends green having done roughly half the work:
#
#   site.yml         no controller_seed (no Location/Region/Node rows, so the
#                    node's cs-agent has nothing to enroll against), no
#                    prometheus file_sd fragments, no firewall on the shared
#                    hosts, no ssh trust from the controller.
#   add-region.yml   the same, plus no controller prep and none of the v1
#                    firewall appends -- the new node is built and then
#                    reachable by nobody.
#
# So: use a region limit to re-run node-only work on an already-converged
# environment, and add back what the run needs when you need more than that
# --- `LIMIT='region_exm003:controller:metrics:backup'`. add-region.yml needs
# no limit at all: its inventory already describes one new region.
LIMIT ?=

INVENTORY = inventories/$(ENV)
LIMIT_ARG = $(if $(LIMIT),--limit $(LIMIT),)
PLAY_ARGS = -i $(INVENTORY) $(VAULT) $(LIMIT_ARG) $(ARGS)

define require_env
	@test -n "$(ENV)" || { \
	  echo "ENV is required: make $@ ENV=<inventory name> (a directory under inventories/)"; \
	  exit 1; }
	@test -d "$(INVENTORY)" || { \
	  echo "No inventory at $(INVENTORY) -- copy inventories/example and edit it."; \
	  exit 1; }
endef

.PHONY: help deps site add-region upgrade-docker maintain-nodes firewall lock-ssh validate add-region-validate lint check check-pins

help:
	@echo "deps                              install the pinned galaxy roles and collections"
	@echo "site ENV=<name>                   greenfield converge (playbooks/site.yml)"
	@echo "add-region ENV=<name>             attach a region to an existing environment"
	@echo "upgrade-docker ENV=<name>         roll docker to its pins on the nodes, one at a"
	@echo "                                  time, in a maintenance window (LIMIT=<node> resumes one)"
	@echo "maintain-nodes ENV=<name>         converge the live nodes one at a time, each inside"
	@echo "                                  a maintenance hold; stops containers only when"
	@echo "                                  dockerd must restart or the node reboot"
	@echo "                                  (ARGS='--check --diff' previews it, no hold)"
	@echo "firewall ENV=<name>               re-render and apply the host firewalls only"
	@echo "                                  (ARGS='--check --diff' shows the change first)"
	@echo "lock-ssh ENV=<name>               the same, refusing any host whose"
	@echo "                                  firewall_allow_ssh_from is empty; then checks"
	@echo "                                  the controller and backup ssh paths"
	@echo "validate ENV=<name>               re-run the post-install checks only"
	@echo "add-region-validate ENV=<name>    the same, for an attached region (add-region.yml)"
	@echo "lint                              ansible-lint, production profile"
	@echo "check                             syntax-check the playbooks and the role harness, then"
	@echo "                                  parse both inventories and render the site contract"
	@echo "                                  and the bootstrap manifest against each, and prove"
	@echo "                                  the public_ipv6 check and load balancer address seed, the"
	@echo "                                  node upgrade selection rules, the maintain-nodes"
	@echo "                                  decision, agent.yml and tailscale comparisons and"
	@echo "                                  deferred docker restarts, the node data"
	@echo "                                  disk classification, the reachability verdict,"
	@echo "                                  the tailnet routing of every pairwise consumer,"
	@echo "                                  tailnet membership and the join-once checks,"
	@echo "                                  the cs-agent backup export settings and"
	@echo "                                  the ssh-source check against the firewall"
	@echo "check-pins                        confirm every pin in versions.yml and requirements.yml"
	@echo "                                  exists upstream (network; not part of check)"
	@echo ""
	@echo "LIMIT=<pattern>, ARGS='...', VAULT='--vault-password-file ...' are honored."
	@echo ""
	@echo "LIMIT=region_<name> selects that region's NODES only -- the plays that"
	@echo "target the controller, metrics and backup hosts then match no host and"
	@echo "are skipped, and the run still ends green. See the note in the Makefile."

# Paths match ansible.cfg's roles_path/collections_path; both are gitignored.
deps:
	$(ANSIBLE_GALAXY) role install --force -r requirements.yml -p galaxy_roles
	$(ANSIBLE_GALAXY) collection install -r requirements.yml -p collections

site:
	$(require_env)
	$(ANSIBLE_PLAYBOOK) $(PLAY_ARGS) playbooks/site.yml

# Attach mode. Do NOT reach for LIMIT here: this playbook already describes
# exactly one new region, and every other play in it targets a shared host
# that a region_* pattern would drop from the run (see the LIMIT note above,
# and docs/attach-mode.md).
add-region:
	$(require_env)
	$(ANSIBLE_PLAYBOOK) $(PLAY_ARGS) playbooks/add-region.yml

# The rolling docker upgrade of the NODES (playbooks/upgrade-docker.yml,
# roles/node_upgrade/README.md): one node at a time, inside a scheduled
# maintenance window, never unattended. Unlike add-region, LIMIT is safe and
# meaningful here -- every play targets nodes alone -- and `LIMIT=<node>` is
# how a node whose run failed part-way is resumed.
upgrade-docker:
	$(require_env)
	$(ANSIBLE_PLAYBOOK) $(PLAY_ARGS) playbooks/upgrade-docker.yml

# Converge the LIVE nodes (playbooks/maintain-nodes.yml, docs/maintain-nodes.md):
# one node at a time, each inside a cs-agent maintenance hold the playbook
# places and releases itself. Customer-impacting -- every node goes into
# maintenance for its turn -- and its tenant containers are stopped and
# started again only when dockerd must restart or the node must reboot. Run
# it in a scheduled window; `ARGS='--check --diff'` previews every node
# without holding any. LIMIT works differently from upgrade-docker: the
# converge also reaches the controller and each node's backup host, and a
# LIMIT that leaves them out is refused -- `LIMIT=<node>:<controller>:<backup>`
# (the refusal names them). That is also how a failed node is resumed.
maintain-nodes:
	$(require_env)
	$(ANSIBLE_PLAYBOOK) $(PLAY_ARGS) playbooks/maintain-nodes.yml

# The host firewalls and nothing else (playbooks/firewall.yml), after an
# inventory change only the firewall reads -- firewall_allow_ssh_from, a
# host's ssh_port, extra allowed addresses. Works on a greenfield and an
# attach inventory alike, treating each host as the playbook that built it
# does. LIMIT is safe here: the firewall renders from inventory alone, so a
# limited host's table still lists every peer.
firewall:
	$(require_env)
	$(ANSIBLE_PLAYBOOK) $(PLAY_ARGS) playbooks/firewall.yml

# The deliberate last step of an install: firewall.yml with every targeted
# host required to set firewall_allow_ssh_from, so none is left accepting ssh
# from anywhere. Preflight refuses a list that does not cover this run's own
# source, each table is applied with an automatic rollback, and the run ends
# by checking the controller's and the nodes' ssh paths (README.md,
# "Restricting ssh"). Preview it with ARGS='--check --diff'.
lock-ssh:
	$(require_env)
	$(ANSIBLE_PLAYBOOK) $(PLAY_ARGS) -e firewall_require_ssh_allowlist=true playbooks/firewall.yml

# Every check in roles/validate carries the `validate` tag (plus its own
# name), so this runs the assertions without re-running the converge.
# `make validate ENV=prod ARGS='--skip-tags borg'` narrows it further.
validate:
	$(require_env)
	$(ANSIBLE_PLAYBOOK) $(PLAY_ARGS) --tags validate playbooks/site.yml

# The attach-mode equivalent. site.yml is the wrong entry point for an
# attached region: its validate play covers hosts this repository did not
# build, while add-region.yml scopes the checks to the controller and the new
# node (docs/attach-mode.md).
add-region-validate:
	$(require_env)
	$(ANSIBLE_PLAYBOOK) $(PLAY_ARGS) --tags validate playbooks/add-region.yml

lint:
	$(ANSIBLE_LINT)

# Parses the playbooks and the per-role harness against the example
# inventory, then both shipped inventories -- no ENV, no connection, and no
# secrets beyond the unencrypted CHANGEME samples those two inventories ship
# (docs/contracts.md rule 6). tests/manifest_render.yml PRINTS the manifest it
# renders, so run it by hand against a real inventory only if you mean to
# print that environment's secrets; its own header says so at length.
#
# The grep is a real regression test, not decoration. A directory inventory is
# parsed in ALPHABETICAL order, so the constructed plugin's source file has to
# sort AFTER the file that defines the hosts or it matches nothing and creates
# no groups -- silently, because a plugin that produces nothing is not an
# error. That is why it is named zz_constructed.yml, and every `--limit
# region_*` in this repository depends on it.
check:
	$(ANSIBLE_PLAYBOOK) --syntax-check -i inventories/example playbooks/site.yml
	$(ANSIBLE_PLAYBOOK) --syntax-check -i inventories/example playbooks/add-region.yml
	$(ANSIBLE_PLAYBOOK) --syntax-check -i inventories/example playbooks/upgrade-docker.yml
	$(ANSIBLE_PLAYBOOK) --syntax-check -i inventories/example playbooks/maintain-nodes.yml
	$(ANSIBLE_PLAYBOOK) --syntax-check -i inventories/example playbooks/firewall.yml
	$(ANSIBLE_PLAYBOOK) --syntax-check -i inventories/example playbooks/fleet-reenroll.yml
	python3 tests/check_dashboards.py dashboards
	$(ANSIBLE_PLAYBOOK) --syntax-check -i inventories/example tests/roles.yml
	$(ANSIBLE_PLAYBOOK) --syntax-check -i tests/fixtures/single-site playbooks/site.yml
	@$(ANSIBLE_INVENTORY) -i inventories/example --graph | grep -q '@region_' || { \
	  echo "inventories/example produced no region_* groups -- the constructed"; \
	  echo "plugin source must sort AFTER hosts.yml (zz_constructed.yml)."; \
	  exit 1; }
	@$(ANSIBLE_INVENTORY) -i tests/fixtures/single-site --graph | grep -q '@region_' || { \
	  echo "tests/fixtures/single-site produced no region_* groups."; exit 1; }
	$(ANSIBLE_PLAYBOOK) -c local -i inventories/example tests/site_contract.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/site_contract.yml
	$(ANSIBLE_PLAYBOOK) -c local -i inventories/example tests/manifest_render.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/manifest_render.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/lb_public_ipv6.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/controller_seed_preview.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/node_upgrade_select.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/maintain_nodes.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/node_storage_classify.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/preflight_reachable.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/preflight_legacy_dns.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/preflight_lb_acme.yml
	$(ANSIBLE_PLAYBOOK) -c local -i inventories/example tests/ssh_port.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/ssh_port.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/node_kernel_uplink_ra.yml
	$(ANSIBLE_PLAYBOOK) -c local -i inventories/example tests/tailscale_routing.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/tailscale_routing.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/tailscale_membership.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/cs_agent_export.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/cs_agent_store_backup.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/cadvisor_unit.yml
	$(ANSIBLE_PLAYBOOK) -c local -i inventories/example tests/backup_server_sshd.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/backup_server_sshd.yml
	$(ANSIBLE_PLAYBOOK) -c local -i inventories/example tests/firewall_ssh_source.yml
	$(ANSIBLE_PLAYBOOK) -c local -i tests/fixtures/single-site tests/firewall_ssh_source.yml
	@echo "check: inventories parse, region groups exist, site contract resolves,"
	@echo "       bootstrap manifest renders and parses as schema 1,"
	@echo "       load balancer record plan follows the ownership rules,"
	@echo "       public_ipv6 is validated and seeded as a load balancer address,"
	@echo "       the two-step attach stops after the seed preview and pins its fingerprint,"
	@echo "       node upgrade container selection and cs-agent result classification hold,"
	@echo "       maintain-nodes decides, compares and defers docker restarts as specified,"
	@echo "       node data disk classification formats only a provably blank disk,"
	@echo "       the reachability check names every host that did not answer,"
	@echo "       every ssh port consumer reads the listening host's own ssh_port,"
	@echo "       the uplink's IPv6 RA fix matches who manages the link,"
	@echo "       every tailnet consumer agrees on which legs ride the tailnet,"
	@echo "       tailnet membership is tailscale_enabled, and a logged-in node is never re-joined,"
	@echo "       cs-agent's backup export block renders only with a bucket and is checked,"
	@echo "       the ssh-source check covers exactly what each host's firewall accepts"

# Online, read-only: every pin in playbooks/group_vars/all/versions.yml (and
# requirements.yml) is looked up at its source -- apt indexes, registries,
# release assets, checksums. Kept out of `check`, which must stay offline.
check-pins:
	python3 tests/check_pins.py
