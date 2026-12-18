#!/bin/bash
set -uo pipefail

CONFIG=/config/config
STATE=/run/firewall
RESOLV=/etc/resolv.conf

log() {
    echo "$(date -Is) $*"
}

# The protected container shares this resolv.conf. With domains in the rules,
# it must ask firewall-dns only: the file points there, and keeps the original
# lines as comments, which firewall-dns and a restart read back.
neuter_resolv() {
    local line
    {
        echo "# container-firewall: names are resolved by firewall-dns, which answers the allowed domains only"
        while IFS= read -r line || [ -n "$line" ]; do
            case "$line" in
                *"# container-firewall"*) ;;
                "# original "*) echo "$line" ;;
                *) echo "# original $line" ;;
            esac
        done < "$RESOLV"
        echo "nameserver 127.0.0.1 # container-firewall"
    } > "$STATE/resolv.new"
    cat "$STATE/resolv.new" > "$RESOLV" || log "warning: cannot write $RESOLV: the protected container keeps its DNS server"
}

# Without domains, puts back the resolv.conf a previous start changed (a
# restart inside the same pod does not give a new one).
restore_resolv() {
    local line
    grep -q '# container-firewall' "$RESOLV" 2> /dev/null || return 0
    {
        while IFS= read -r line || [ -n "$line" ]; do
            case "$line" in
                *"# container-firewall"*) ;;
                "# original "*) echo "${line#\# original }" ;;
            esac
        done < "$RESOLV"
    } > "$STATE/resolv.new"
    cat "$STATE/resolv.new" > "$RESOLV" || log "warning: cannot write $RESOLV"
}

lockdown='table inet container_firewall
delete table inet container_firewall
table inet container_firewall {
    chain output {
        type filter hook output priority filter; policy drop;
        oif "lo" accept
    }
}'
if ! nft -f - <<< "$lockdown"; then
    log "cannot apply rules: the container needs the NET_ADMIN capability"
    exit 1
fi

mkdir -p "$STATE"
chmod 755 "$STATE"
rm -f "$STATE/check.sock" "$STATE/dns.pid"
if ! firewall-rules "$CONFIG" > "$STATE/rules" || ! nft -f "$STATE/rules"; then
    log "rules not applied: everything but loopback is dropped"
    exit 1
fi
chmod 600 "$STATE/rules"
firewall-state | sha256sum > "$STATE/expected"
chmod 600 "$STATE/expected"
log "rules applied from $CONFIG"
nft list table inet container_firewall

if grep -q '^# domain ' "$STATE/rules"; then
    # What firewall-dns needs from the rules: the file of the rules is for root only.
    grep '^# ' "$STATE/rules" > "$STATE/names"
    chmod 644 "$STATE/names"
    setpriv --reuid=65533 --regid=65533 --clear-groups --no-new-privs \
        --bounding-set=-all,+net_admin,+net_bind_service --inh-caps=-all,+net_admin,+net_bind_service \
        --ambient-caps=-all,+net_admin,+net_bind_service \
        python3 /usr/local/bin/firewall-dns &
    echo $! > "$STATE/dns.pid"
    for _ in $(seq 50); do
        grep -q '0100007F:0035' /proc/net/udp && break
        sleep 0.1
    done
    if ! grep -q '0100007F:0035' /proc/net/udp; then
        log "firewall-dns did not start: only what the rules allow is reachable, and no name resolves"
        exit 1
    fi
    neuter_resolv
else
    restore_resolv
fi

setpriv --reuid=65534 --regid=65534 --clear-groups --no-new-privs \
    --bounding-set=-all,+net_bind_service --inh-caps=-all,+net_bind_service --ambient-caps=-all,+net_bind_service \
    socat TCP-LISTEN:80,bind=127.0.0.1,reuseaddr,fork EXEC:/usr/local/bin/firewall-health &
log "health check on http://127.0.0.1:80"

exec setpriv --bounding-set=-all,+net_admin --inh-caps=-all --no-new-privs \
    socat UNIX-LISTEN:"$STATE/check.sock",fork,mode=666 EXEC:/usr/local/bin/firewall-check
