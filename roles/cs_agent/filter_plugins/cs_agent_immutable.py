"""Which agent.yml keys must never change on a running node, and whether a
render would change them.

tasks/immutable_check.yml hands cs_agent_immutable_changes the node's current
/etc/computestacks/agent.yml and what this role would render now;
tests/maintain_nodes.yml feeds it canned documents. Nothing here reads a host.

playbooks/maintain-nodes.yml converges a LIVE node -- inside a cs-agent
maintenance hold, with its tenant containers running -- and refuses, before
it takes the hold, to touch a node whose render would move any of these:

* store.data_dir             where control.db lives: the hold itself, the
                             task queue, the changelog. A new path is an
                             empty database and a node that has forgotten it
                             is in maintenance.
* metadata.admin_token_hash  the controller's admin Bearer. A different hash
                             locks the controller out of the node. The ONE
                             allowed change is from a non-empty hash to ""
                             (`allow_admin_hash_blank`, set when the node has
                             `cs_agent_admin_http: false`): that deliberately
                             closes the old admin path. This gate only allows
                             the blanking; tasks/admin_http_close_check.yml
                             enforces its precondition -- the controller has
                             the node on the `fleet` transport with a fresh
                             stream -- before any run renders it.
* metadata.listen_addr       the metadata front door customer containers and
                             the controller dial.
* backups.key                the borg passphrase every existing repository on
                             the backup server is encrypted with. A changed
                             value (a re-generated key, or a migrated one that
                             gained a trailing newline) makes every backup of
                             the node unreadable to the agent.
* backups.borg.ssh.{user, host, port, host_path}
                             where those repositories live.

cs_agent_admin_http_closing and cs_agent_fleet_close_ready are that
precondition's two pure halves: whether this run would close the path, and
whether the controller's answer allows it.

The comparison is by sha256 of each value's canonical JSON, so the result --
and therefore any message built from it -- carries key NAMES only, never a
value: agent.yml holds the passphrase and the token hash.
"""

import hashlib
import json

import yaml

IMMUTABLE_KEYS = (
    "store.data_dir",
    "metadata.admin_token_hash",
    "metadata.listen_addr",
    "backups.key",
    "backups.borg.ssh.user",
    "backups.borg.ssh.host",
    "backups.borg.ssh.port",
    "backups.borg.ssh.host_path",
)

_ABSENT = object()


def _load(doc):
    if isinstance(doc, dict):
        return doc
    if doc is None:
        return {}
    if isinstance(doc, (bytes, bytearray)):
        doc = doc.decode("utf-8")
    loaded = yaml.safe_load(str(doc)) if str(doc).strip() else {}
    if loaded is None:
        return {}
    if not isinstance(loaded, dict):
        raise ValueError("agent.yml is not a YAML mapping")
    return loaded


def _get(doc, path):
    cur = doc
    for part in path.split("."):
        if not isinstance(cur, dict) or part not in cur:
            return _ABSENT
        cur = cur[part]
    return cur


def _digest(value):
    if value is _ABSENT:
        return None
    # Scalars compare as strings: an older render that wrote `port: 22` and a
    # newer one that writes `port: "22"` mean the same thing to the agent.
    if not isinstance(value, (dict, list)):
        value = "" if value is None else str(value)
    blob = json.dumps(value, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(blob.encode("utf-8")).hexdigest()


def immutable_changes(current, rendered, keys=None, allow_admin_hash_blank=False,
                      allow_admin_hash_reopen=False):
    """[{key, change}] for every immutable key the render would change.

    `change` is `changed`, `added` (absent now, present in the render) or
    `removed`. Empty when the render leaves every one of them as it is.
    `current` and `rendered` are agent.yml texts (or already-parsed dicts).

    `allow_admin_hash_blank` excuses exactly one change: metadata.admin_token_hash
    going from a non-empty value to "". `allow_admin_hash_reopen` excuses its
    reverse, "" to a non-empty value (admin HTTP turned back on: the hash is
    rendered from the controller's token, so it matches what the controller
    sends). Every other change to that key (a different hash, an added or
    removed key) is still reported.
    """
    cur = _load(current)
    new = _load(rendered)
    out = []
    for key in keys or IMMUTABLE_KEYS:
        a = _digest(_get(cur, key))
        b = _digest(_get(new, key))
        if a == b:
            continue
        if (
            allow_admin_hash_blank
            and key == "metadata.admin_token_hash"
            and b == _digest("")
            and a is not None
            and a != _digest("")
        ):
            continue
        if (
            allow_admin_hash_reopen
            and key == "metadata.admin_token_hash"
            and a == _digest("")
            and b is not None
            and b != _digest("")
        ):
            continue
        if a is None:
            change = "added"
        elif b is None:
            change = "removed"
        else:
            change = "changed"
        out.append({"key": key, "change": change})
    return out


def _as_bool(value):
    if isinstance(value, str):
        return value.strip().lower() in ("1", "true", "yes", "on", "y")
    return bool(value)


def admin_http_closing(current, admin_http):
    """True when a render with this `admin_http` would close the old admin path.

    `current` is the node's agent.yml text, or None when it has none yet.
    Closing means admin_http is false AND the node does not already carry an
    empty metadata.admin_token_hash: no agent.yml (a new node), an empty file,
    a non-empty hash, or no such key at all (conservative: nothing proves the
    path is closed, so the caller checks). A key already "" (or null) is a
    path closed by an earlier run; converging it again changes nothing.
    """
    if _as_bool(admin_http):
        return False
    if current is None:
        return True
    value = _get(_load(current), "metadata.admin_token_hash")
    if value is _ABSENT:
        return True
    return _digest(value) != _digest("")


def fleet_close_ready(lines):
    """True only when the last non-blank line is exactly `fleet fresh`.

    `lines` is the stdout_lines (or stdout) of admin_http_close_check.yml's
    controller query, which prints `missing` or `<control_transport>
    <fresh|stale>`. Anything else -- no output, `http_admin fresh`,
    `fleet stale`, a stack trace -- is not ready.
    """
    if lines is None:
        return False
    if isinstance(lines, (bytes, bytearray)):
        lines = lines.decode("utf-8", "replace")
    if isinstance(lines, str):
        lines = lines.splitlines()
    nonblank = [str(line).strip() for line in lines if str(line).strip()]
    return bool(nonblank) and nonblank[-1] == "fleet fresh"


class FilterModule(object):
    def filters(self):
        return {
            "cs_agent_immutable_changes": immutable_changes,
            "cs_agent_admin_http_closing": admin_http_closing,
            "cs_agent_fleet_close_ready": fleet_close_ready,
        }
