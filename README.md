# container-firewall

A container that restricts the network of another container.

The other container joins its network namespace (`network_mode:
service:container-firewall` in Compose, `--network container:<name>` with
`docker run`, or the same pod in Kubernetes). It then has no network of its own:
all its traffic goes through the rules this container applied, and without
`NET_ADMIN` it cannot change them.

Built first for [agent](https://github.com/Adsdworld/agent), usable in front of
any container.

## Contract

- It applies the rules of `/config/config`, mounted read-only, and drops
  everything else.
- Once the rules are applied, two processes stay (three with domains, see
  [Names](#names)):
  - the checker, root with no capability but `NET_ADMIN`, listening only on a
    Unix socket inside this container: on each request it compares the rules
    in force with the ones it applied, applies them again when they differ,
    says so in its output, and answers whether the rules are in force;
  - the health check, as `nobody` with no capability but binding port 80:
    each `GET http://127.0.0.1/` asks the checker, then answers `Ok` when the
    rules are in force at that moment, `503 Unverified` otherwise. It holds no
    privilege: all a caller can do is ask for a check.
- The checker is the container's main process: if it stops, the container
  stops.
- The container behind it can check that address at start: it only sees it
  from inside this container's network, so it can refuse to start without the
  firewall.
- It depends on nothing but the ability of the container engine to share a
  network namespace, which Docker, Podman, containerd and Kubernetes all have.

## Run

```yaml
services:
  firewall:
    image: ghcr.io/adsdworld/container-firewall:latest
    cap_add: [NET_ADMIN]
    volumes:
      - ./firewall/config:/config:ro
  protected:
    image: <the container to protect>
    network_mode: service:firewall
    depends_on:
      firewall:
        condition: service_healthy
        restart: true
```

- The rules are read once, when the container starts: to change them, edit
  `/config/config` and restart the firewall, then the protected container
  (Compose does both with `restart: true`).
- Ports the protected container must publish are published on the firewall,
  since it owns the network. Port 80 of `127.0.0.1` is taken by the health
  check.
- `docker logs firewall` shows the rules in force.

### Health check

The image declares it: ready at the first `Ok`, not ready at the first
failure. It is checked every second for the first 10 seconds, so the
container is ready as soon as the rules are in force, then every 10 seconds.
Docker Engine 25 or later is needed for `--start-interval`.

```dockerfile
HEALTHCHECK --interval=10s --timeout=6s --start-period=10s --start-interval=1s --retries=1 \
    CMD curl -fsS http://127.0.0.1/ | grep -qx Ok
```

The same in Kubernetes:

```yaml
readinessProbe:
  exec:
    command: [sh, -c, "curl -fsS http://127.0.0.1/ | grep -qx Ok"]
  initialDelaySeconds: 1
  periodSeconds: 10
  timeoutSeconds: 6
  successThreshold: 1
  failureThreshold: 1
```

### Failing closed

- First thing at start, everything but loopback is dropped.
- An invalid line in the rules, or a missing `NET_ADMIN`, stops the container
  with that lockdown in place: the health check never answers, so a protected
  container that waits for it never starts, and one already running has no
  network.

### Checking the firewall from the protected container

The health check is on the loopback of the shared network: the protected
container sees it only from behind the firewall. Its entrypoint can refuse to
start without it:

```bash
if [ "$(curl -fsS -m 5 http://127.0.0.1/)" != Ok ]; then
    echo "no firewall in front of this container" >&2
    exit 1
fi
```

## Rules

```
# Switches
ipv4 on
ipv6 off
internet on

# Private hosts the container may reach
allow 192.168.1.0/24 tcp 80,443
allow 192.168.1.2 tcp 8888,30000-30100
allow 10.0.0.53 udp 53 # the local DNS

# Hosts by name
allow claude.ai tcp 443 # that name only
allow *.claude.ai tcp 443 # one label below: www.claude.ai, not a.b.claude.ai
allow **.claude.ai tcp 443 # any depth below: a.b.claude.ai, not claude.ai itself
```

Each line is a switch or a rule, and `#` starts a comment that runs to the end
of the line; blank lines are ignored. The defaults are `ipv4 on`, `ipv6 off`,
`internet on`, and no `allow` line.

- `ipv4 on|off`, `ipv6 on|off`: circuit breakers. `off` drops all traffic of
  that protocol, whatever the other lines say, except on loopback.
- `internet on`: any address outside the private ranges is reachable, and so
  are the DNS servers the container uses (unless a line names a domain, see
  [Names](#names)).
- `internet off`: no address outside the private ranges is reachable, and no
  DNS server either, Docker's embedded DNS included, unless an `allow` line
  names it. No exception for any provider.
- `allow <address or range> <tcp|udp> <ports>`: on the private ranges, only
  these are reachable, whether the internet is on or off.
- `allow <domain> <tcp|udp> <ports>`: the same, for what the name resolves to.
  `claude.ai` is that name only; `*.claude.ai` is any name one label below
  it; `**.claude.ai` is any name below it, at any depth, but not `claude.ai`
  itself. A name can be the one of another container, such as a Compose
  service.
- Everything else is dropped.
- [`examples/config`](examples/config) is a complete file.

The private ranges are `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, and for
IPv6 `fc00::/7`. `100.64.0.0/10` (carrier-grade NAT) and the link-local ranges
(`169.254.0.0/16`, `fe80::/10`, cloud metadata services) are not private: they
are only reachable through an `allow` line.

The firewall only sees direct connections: an allowed host that reaches the
internet itself (a proxy, an MCP server fetching web pages) is a way out it
cannot close.

## Names

As soon as one `allow` line names a domain, the firewall is the DNS server of
the protected container, and it answers the allowed names only:

- `/etc/resolv.conf`, which the protected container shares with the firewall,
  points to `firewall-dns`, a small resolver in this container. The lines it
  had stay in the file as comments, and the resolver reads them back.
- For a name an `allow` line matches, and for A and AAAA records only,
  `firewall-dns` asks the DNS servers this container had, answers, and opens
  the addresses of the answer in the nftables table, for the ports of that
  line, for the lifetime of the record (at least 30 seconds, and 30 more). No
  address is written in the file, and a CDN that changes its addresses keeps
  working.
- Any other name, or any other type of record (TXT, MX, HTTPS...), gets no
  answer, `internet on` or off. `docker logs` shows the names it refused, to
  know what to allow.
- `firewall-dns` runs as user 65533 with no capability but `NET_ADMIN`, to
  fill the sets, and binding port 53. It is the only user the rules let reach
  the DNS servers, and the only one that reaches Docker's embedded DNS
  (`127.0.0.11`), which would otherwise answer any name the host's resolvers
  do. If it stops, the health check fails.

What this does not cover:

- A name is a way to talk to its DNS server: a process that puts data in the
  labels of an allowed name (`<data>.claude.ai`) sends it to the DNS servers
  of that domain. Only allow domains whose DNS you trust, and prefer exact
  names to `*.` and `**.`.
- Names that share an address (a CDN) share it: while it is open, the other
  sites on it are reachable too.
- The protected container must not run as root with `CAP_SETUID`: it could
  become user 65533. A root process also reaches the resolvers Docker's
  embedded DNS forwards to (`# ExtServers` in `resolv.conf`).
- It needs the `resolv.conf` to be shared. Docker does it with `--network
  container:`; in a pod, each container gets the same file from the kubelet,
  which was not checked. If this container cannot write it, it says so and
  the protected container keeps its DNS server.

## How it works

`firewall-rules` turns the file into an nftables table, `inet
container_firewall`, with a single `output` chain whose policy is `drop`.
Only outgoing traffic is filtered: the replies to an incoming connection
belong to it, so the circuit breakers cut both directions.

Each domain line has two sets in that table, `dyn_N_4` and `dyn_N_6`, which
the rule of the line points to and `firewall-dns` fills. Their content is not
part of what the checker compares with the rules it applied.

## Ecosystem

Part of a set of containers around [container-agent-claude](https://github.com/Adsdworld/container-agent-claude),
which runs Claude Code as an autonomous agent in a Docker container or on Kubernetes:

- [container-browser](https://github.com/Adsdworld/container-browser): a browser the agent drives, with a profile a person signs in to once
- [container-backup](https://github.com/Adsdworld/container-backup): keeps a versioned copy of the agent's folders, out of its reach
- [container-agent-to-agent](https://github.com/Adsdworld/container-agent-to-agent): lets other agents reach it over the A2A protocol

## License

Apache-2.0
