# Contributing

Thank you for helping. This page tells you how to get the software, how to give
feedback and how to propose a change.

## Get it

The image is `ghcr.io/adsdworld/container-firewall`, and the source is this
repository. The [README](README.md) shows the rules and a Compose file.

## Give feedback

- **A bug:** open an [issue](https://github.com/Adsdworld/container-firewall/issues/new/choose)
  with the bug report form: the version of the image, your rules, what you did,
  what you expected and what happened. Reports and answers stay public.
- **An idea or a question:** open an issue too. Existing ideas are listed there.
- **A vulnerability:** do not open an issue, see [SECURITY.md](SECURITY.md).

You can write in English or in French; the documentation and the code are in English.

## Propose a change

1. Fork the repository and make a branch from `main`.
2. Make the change, small and with a clear purpose.
3. Open a pull request that says what changes and why. A maintainer reviews it,
   and it is merged when the checks pass.

### What a change must have

- **Scripts** (`rootfs/usr/local/bin/*`) pass `bash -n` and
  [ShellCheck](https://www.shellcheck.net) without warning; `firewall-dns`
  parses with Python 3. The `Dockerfile` passes
  [hadolint](https://github.com/hadolint/hadolint).
- **A test for any new behaviour**, in `.github/workflows/image.yml`: a step that
  runs `firewall-rules` on a config and checks the rules, or a scenario in the
  smoke test that starts the firewall and a protected container. A fixed bug
  comes with a test that fails without the fix.
- **Documentation:** the README or [docs/reference.md](docs/reference.md) says
  what changed, in the same pull request.
- **Plain, simple code.** Prefer removing a feature to keeping a compatibility
  layer nobody asked for.

### Build and test

```bash
docker build -t container-firewall:test .
shellcheck rootfs/usr/local/bin/{entrypoint.sh,firewall-check,firewall-health,firewall-rules,firewall-state,firewall-upstreams}
```

The tests are the steps of the `Image` workflow: the rules (no Docker needed:
`rootfs/usr/local/bin/firewall-rules <config> <resolv.conf>` prints them) and
the smoke test, which needs Docker. They run on every pull request, and the
image is published only when they pass.
