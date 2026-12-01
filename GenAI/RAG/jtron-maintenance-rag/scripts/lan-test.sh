#!/usr/bin/env bash
# lan-test.sh — verify that a client on the same LAN can reach the Jtron
# Maintenance RAG site. Run this on any colleague's laptop (macOS / Linux /
# WSL). Requires: bash, curl, openssl. Optional: jq, ping, dig/host.
#
# Usage:
#   ./lan-test.sh                               # defaults: host rag.jtron.local, ip 192.168.3.56
#   ./lan-test.sh --host rag.jtron.local        # override hostname
#   ./lan-test.sh --ip 192.168.3.56             # override IP
#   ./lan-test.sh --auth                        # also try a throwaway register+login
#
# Exit code: 0 if every mandatory check passes, 1 otherwise.

set -u

HOST="rag.jtron.local"
IP="192.168.3.56"
HTTP_PORT=8080
HTTPS_PORT=8443
WITH_AUTH=0

while [ $# -gt 0 ]; do
    case "$1" in
        --host)       HOST="$2"; shift 2;;
        --ip)         IP="$2";   shift 2;;
        --http-port)  HTTP_PORT="$2";  shift 2;;
        --https-port) HTTPS_PORT="$2"; shift 2;;
        --auth) WITH_AUTH=1; shift;;
        -h|--help)
            sed -n '2,15p' "$0"; exit 0;;
        *) echo "unknown argument: $1" >&2; exit 2;;
    esac
done

# ----- colors -----
if [ -t 1 ]; then
    G="\033[32m"; R="\033[31m"; Y="\033[33m"; D="\033[2m"; N="\033[0m"
else
    G=""; R=""; Y=""; D=""; N=""
fi

pass=0; fail=0; warn=0
PASS() { printf " ${G}PASS${N} %s\n" "$1"; pass=$((pass+1)); }
FAIL() { printf " ${R}FAIL${N} %s\n" "$1"; fail=$((fail+1)); }
WARN() { printf " ${Y}WARN${N} %s\n" "$1"; warn=$((warn+1)); }
INFO() { printf " ${D}info${N} %s\n" "$1"; }
HEAD() { printf "\n${D}# %s${N}\n" "$1"; }

# ----- 1. basic reachability -----
HEAD "1. reachability to $IP"
if command -v ping >/dev/null 2>&1; then
    if ping -c 2 -W 2 "$IP" >/dev/null 2>&1; then
        PASS "ping $IP responds"
    else
        WARN "ping $IP failed (ICMP may be blocked; curl checks below are what matter)"
    fi
else
    INFO "ping not installed, skipping"
fi

if curl -sS -o /dev/null --max-time 4 "http://$IP:$HTTP_PORT" ; then
    PASS "TCP reach $IP:$HTTP_PORT"
else
    FAIL "cannot reach $IP:$HTTP_PORT (check your network/subnet and the server's firewall)"
fi

if curl -ksS -o /dev/null --max-time 4 "https://$IP:$HTTPS_PORT" ; then
    PASS "TCP reach $IP:$HTTPS_PORT"
else
    FAIL "cannot reach $IP:$HTTPS_PORT (is $HTTPS_PORT open in ufw?  'sudo ufw allow $HTTPS_PORT/tcp' on the server)"
fi

# ----- 2. hostname resolution -----
HEAD "2. hostname resolution for $HOST"
resolved="$(getent hosts "$HOST" 2>/dev/null | awk '{print $1; exit}')"
if [ -z "$resolved" ]; then
    # macOS doesn't have getent
    resolved="$(python3 -c "import socket;print(socket.gethostbyname('$HOST'))" 2>/dev/null || true)"
fi

if [ -z "$resolved" ]; then
    FAIL "$HOST does not resolve — add '$IP   $HOST' to /etc/hosts (or C:\\Windows\\System32\\drivers\\etc\\hosts as admin)"
elif [ "$resolved" != "$IP" ]; then
    WARN "$HOST resolves to $resolved, not $IP"
else
    PASS "$HOST → $IP"
fi

# ----- 3. HTTP → HTTPS redirect -----
HEAD "3. http://$HOST:$HTTP_PORT → https redirect"
status="$(curl -s -o /dev/null -w '%{http_code}' --max-time 4 --resolve "$HOST:$HTTP_PORT:$IP" "http://$HOST:$HTTP_PORT/")"
location="$(curl -sI --max-time 4 --resolve "$HOST:$HTTP_PORT:$IP" "http://$HOST:$HTTP_PORT/" | awk 'tolower($1)=="location:"{print $2}' | tr -d '\r\n')"
if [ "$status" = "301" ] || [ "$status" = "302" ] || [ "$status" = "308" ]; then
    case "$location" in
        https://*) PASS "$HTTP_PORT redirects to $location" ;;
        *)         WARN "$HTTP_PORT redirects, but Location is $location" ;;
    esac
else
    FAIL "expected a redirect from port $HTTP_PORT, got HTTP $status"
fi

# ----- 4. HTTPS /healthz through the site -----
HEAD "4. https://$HOST:$HTTPS_PORT/healthz"
body="$(curl -ksS --max-time 6 --resolve "$HOST:$HTTPS_PORT:$IP" "https://$HOST:$HTTPS_PORT/healthz")"
if [ "$body" = '{"status":"ok"}' ]; then
    PASS "healthz returned OK"
else
    FAIL "healthz returned unexpected body: $body"
fi

# ----- 5. TLS certificate inspection -----
HEAD "5. TLS certificate on https://$HOST:$HTTPS_PORT"
cert="$(echo | openssl s_client -connect "$IP:$HTTPS_PORT" -servername "$HOST" -showcerts 2>/dev/null \
       | openssl x509 -noout -subject -issuer -dates -ext subjectAltName 2>/dev/null)"
if [ -z "$cert" ]; then
    FAIL "could not retrieve a TLS certificate"
else
    PASS "certificate retrieved"
    printf "%s\n" "$cert" | sed 's/^/        /'
    echo "$cert" | grep -q "$HOST" && PASS "$HOST is in cert SAN/CN" || WARN "$HOST not found in cert SAN/CN"
    echo "$cert" | grep -q "$IP"   && PASS "$IP is in cert SAN"       || INFO "$IP not in cert SAN (not required)"
fi

# ----- 6. optional: register + login round-trip -----
if [ "$WITH_AUTH" -eq 1 ]; then
    HEAD "6. auth round-trip (register + me + logout)"
    jar="$(mktemp)"
    email="lantest-$(date +%s)@jtron-tech.com"
    password="lantest-$(openssl rand -hex 8)"
    reg="$(curl -ksS --max-time 6 --resolve "$HOST:$HTTPS_PORT:$IP" \
            -c "$jar" -X POST "https://$HOST:$HTTPS_PORT/auth/register" \
            -H 'content-type: application/json' \
            -d "{\"email\":\"$email\",\"password\":\"$password\",\"display_name\":\"LAN Test\"}")"
    case "$reg" in
        *"\"email\":\"$email\""*)
            PASS "register succeeded for $email"
            ;;
        *)
            FAIL "register failed: $reg"
            ;;
    esac
    me="$(curl -ksS --max-time 6 --resolve "$HOST:$HTTPS_PORT:$IP" \
          -b "$jar" "https://$HOST:$HTTPS_PORT/auth/me")"
    case "$me" in
        *"\"email\":\"$email\""*) PASS "/auth/me recognised the cookie" ;;
        *) FAIL "/auth/me failed: $me" ;;
    esac
    curl -ksS --max-time 6 --resolve "$HOST:$HTTPS_PORT:$IP" -b "$jar" \
         -X POST "https://$HOST:$HTTPS_PORT/auth/logout" -o /dev/null -w '' || true
    INFO "left a throwaway account $email on the server; clean it up with:"
    INFO "  docker compose exec backend python -m scripts.users delete $email -y"
    rm -f "$jar"
fi

# ----- summary -----
HEAD "summary"
printf " %spass%s=%d  %sfail%s=%d  %swarn%s=%d\n" "$G" "$N" "$pass" "$R" "$N" "$fail" "$Y" "$N" "$warn"
if [ "$fail" -gt 0 ]; then
    exit 1
fi
exit 0
