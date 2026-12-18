# Reference

The details behind the [README](../README.md).

## Names

As soon as one `allow` line names a domain, the firewall is the DNS server of
the protected container, and it answers the allowed names only:

- `/etc/resolv.conf`, which the protected container shares with the firewall,
  points to `firewall-dns`, a small resolver in this container. The lines it
  had stay in the file as comments, and the resolver reads them back.
- For a name an `allow` line matches, and for A and AAAA records only,
  `firewall-dns` asks the DNS servers this container had, answers, and opens
  the addresses of the answer in the nftables table, for the ports of that
  line, for the lifetime of the record (at least 30 seconds, and 30 more). A
  CDN that changes its addresses keeps working.
  A name matched by `*.` or `**.` never opens an address that is not public
  (private ranges, loopback, link-local, cloud metadata): whoever controls a
  name under a wildcard controls its answer. To reach a private address by
  name, write the name in full.
- Any other name, or any other type of record (TXT, MX, HTTPS...), gets no
  answer, `internet on` or off. `docker logs` shows the names it refused, to
  know what to allow.
- `firewall-dns` runs as user 65533 with no capability but `NET_ADMIN`, to
  fill the sets, and binding port 53. It is the only user the rules let reach
  the DNS servers, and the only one that reaches a DNS server on loopback,
  such as Docker's embedded DNS (`127.0.0.11`), which answers any name the
  host's resolvers do and which the rules cannot see. This holds with `internet
  off` too, unless an `allow` line names that server. If `firewall-dns`
  stops, the health check fails. Run the protected container as a user other
  than root.
- It needs the `resolv.conf` to be shared, which Docker does with `--network
  container:`. If this container cannot write it, it says so and the protected
  container keeps its DNS server.

## Contract

- It applies the rules of `/config/config`, mounted read-only, and drops
  everything else.
- Once the rules are applied, two processes stay (three with domains):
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

## How it works

`firewall-rules` turns the file into an nftables table, `inet
container_firewall`, with a single `output` chain whose policy is `drop`.
Only outgoing traffic is filtered: the replies to an incoming connection
belong to it, so the circuit breakers cut both directions.

Each domain line has two sets in that table, `dyn_N_4` and `dyn_N_6`, which
the rule of the line points to and `firewall-dns` fills. Their content is not
part of what the checker compares with the rules it applied.
