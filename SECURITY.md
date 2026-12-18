# Security policy

## Reporting a vulnerability

Please do not open a public issue for a vulnerability.

Report it privately with GitHub: open the
[Security tab](https://github.com/Adsdworld/container-firewall/security) of this
repository and choose **Report a vulnerability**. Say what you found, how to
reproduce it and which version of the image you used.

You get an answer within 14 days. A vulnerability of medium severity or higher
(CVSS 4.0 or more) is fixed within 60 days, and the fix is published in a release
whose notes name it. You are credited unless you prefer not to be.

## What is covered

- the image and its scripts (`rootfs/`, `Dockerfile`);
- the workflows that build and publish the image.

A report is a vulnerability when the protected container, without `NET_ADMIN`
and running as a user other than root, can reach an address or resolve a name
the rules do not allow, or can change or stop the rules.

## What is not a vulnerability

- Data sent in the labels of an allowed name (`<data>.example.com`) reaches the
  DNS servers of that domain. Allow only domains whose DNS you trust, and prefer
  names written in full to wildcards.
- Two names behind the same address of a CDN share the opening of that address.
- A protected container that runs as root, with `CAP_SETUID`, can act as the
  resolver's user, and a root process reaches the resolvers of Docker's embedded
  DNS. Run the protected container as another user and drop `SETUID` and `SETGID`.
- A protected container given `NET_ADMIN` can change the rules: do not give it.

## Supported versions

The latest release, and the image built from `main`.
