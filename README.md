# container-firewall

[![Image](https://github.com/Adsdworld/container-firewall/actions/workflows/image.yml/badge.svg?branch=main)](https://github.com/Adsdworld/container-firewall/actions/workflows/image.yml)
[![License](https://img.shields.io/github/license/Adsdworld/container-firewall)](LICENSE)
[![Container image](https://img.shields.io/badge/ghcr.io-container--firewall-blue?logo=docker)](https://github.com/Adsdworld/container-firewall/pkgs/container/container-firewall)
[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/18353/badge)](https://www.bestpractices.dev/projects/18353)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/Adsdworld/container-firewall/badge)](https://scorecard.dev/viewer/?uri=github.com/Adsdworld/container-firewall)

**A firewall in front of any container: it reaches only what you allow, by
address or by domain, and cannot change the rules.**

The other container joins this one's network namespace (`network_mode:
service:container-firewall` in Compose, `--network container:<name>` with
`docker run`, or the same pod in Kubernetes). It then has no network of its own:
all its traffic goes through the rules this container applied, and without
`NET_ADMIN` it cannot change them.

Built first for [container-agent-claude](https://github.com/Adsdworld/container-agent-claude),
usable in front of any container.

## Quick start

The rules, in `./firewall/config/config`:

```
internet off                      # nothing outside the private ranges...
allow claude.ai tcp 443           # ...but this name
allow *.claude.ai tcp 443         # any name one label below it
allow **.claude.ai tcp 443        # any name below it, at any depth
allow 192.168.1.0/24 tcp 80,443   # and this local network
allow 192.168.1.2 tcp 8888,30000-30100   # ports: a list, and ranges
```

The container to protect, behind it:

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

Only the names and addresses you wrote are reachable, and only on the ports
you wrote. The names resolve through the firewall, which is the only DNS server
the protected container can use: no address to write down, and no way out
through DNS.

## Ecosystem

Part of a set of containers around [container-agent-claude](https://github.com/Adsdworld/container-agent-claude),
which runs Claude Code as an autonomous agent in a Docker container or on Kubernetes:

- [container-browser](https://github.com/Adsdworld/container-browser): a browser the agent drives, with a profile a person signs in to once
- [container-backup](https://github.com/Adsdworld/container-backup): keeps a versioned copy of the agent's folders, out of its reach
- [container-agent-to-agent](https://github.com/Adsdworld/container-agent-to-agent): lets other agents reach it over the A2A protocol

## Rules

Each line is a switch or a rule, and `#` starts a comment that runs to the end
of the line; blank lines are ignored. The defaults are `ipv4 on`, `ipv6 off`,
`internet on`, and no `allow` line.

- `ipv4 on|off`, `ipv6 on|off`: circuit breakers. `off` drops all traffic of
  that protocol, whatever the other lines say, except on loopback.
- `internet on`: any address outside the private ranges is reachable, and so
  are the DNS servers the container uses (unless a line names a domain, see
  [Names](docs/reference.md#names)).
- `internet off`: no address outside the private ranges is reachable, and no
  DNS server either (a DNS server on loopback, such as Docker's embedded DNS,
  included), unless an `allow` line names it. No exception for any provider.
- `allow <address or range> <tcp|udp> <ports>`: on the private ranges, only
  these are reachable, whether the internet is on or off.
- `allow <domain> <tcp|udp> <ports>`: the same, for what the name resolves to.
  `claude.ai` is that name only; `*.claude.ai` is any name one label below
  it (`www.claude.ai`, not `a.b.claude.ai`); `**.claude.ai` is any name below
  it, at any depth, but not `claude.ai` itself. A name can be the one of
  another container, such as a Compose service.
- Everything else is dropped.
- [`examples/config`](examples/config) is a complete file.

The private ranges are `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, and for
IPv6 `fc00::/7`. `100.64.0.0/10` (carrier-grade NAT) and the link-local ranges
(`169.254.0.0/16`, `fe80::/10`, cloud metadata services) are not private: they
are only reachable through an `allow` line.

The firewall only sees direct connections: an allowed host that reaches the
internet itself (a proxy, an MCP server fetching web pages) is a way out it
cannot close.

The rules are read once, when the container starts: to change them, edit
`/config/config` and restart the firewall, then the protected container
(Compose does both with `restart: true`). Ports the protected container must
publish are published on the firewall, since it owns the network. Port 80 of
`127.0.0.1` is taken by the health check, and `docker logs firewall` shows the
rules in force.

## Going further

The details are in [docs/reference.md](docs/reference.md):

- [Names](docs/reference.md#names): how the domains in `allow` lines resolve, and what answers the DNS queries.
- [Contract](docs/reference.md#contract): what runs in the container, and what it guarantees.
- [Health check](docs/reference.md#health-check): for Docker and Kubernetes, and how the protected container can check the firewall.
- [Failing closed](docs/reference.md#failing-closed): what happens on an invalid rule.
- [How it works](docs/reference.md#how-it-works): the nftables table.

## License

Apache-2.0
