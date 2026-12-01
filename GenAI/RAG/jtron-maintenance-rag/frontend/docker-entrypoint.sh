#!/bin/sh
# Generate a self-signed TLS cert on first start, then launch nginx.
# The cert lives in /etc/nginx/certs (mount a named volume to persist it).
# Replace server.crt / server.key with IT-issued files to use a real cert.

set -eu

CERT_DIR=/etc/nginx/certs
CERT_FILE="${CERT_DIR}/server.crt"
KEY_FILE="${CERT_DIR}/server.key"
HOSTNAME="${SITE_HOSTNAME:-rag.jtron.local}"
# IPs the cert should also be valid for; space-separated
SAN_IPS="${SITE_SAN_IPS:-192.168.3.56 127.0.0.1}"

mkdir -p "$CERT_DIR"

if [ ! -f "$CERT_FILE" ] || [ ! -f "$KEY_FILE" ]; then
    echo "generating self-signed cert for CN=${HOSTNAME} (SANs: ${HOSTNAME} ${SAN_IPS})"
    san_lines=""
    i=1
    san_lines="${san_lines}DNS.${i} = ${HOSTNAME}
"
    for ip in $SAN_IPS; do
        i=$((i + 1))
        san_lines="${san_lines}IP.${i} = ${ip}
"
    done

    cat >/tmp/openssl.cnf <<EOF
[ req ]
distinguished_name = req_distinguished_name
x509_extensions = v3_req
prompt = no

[ req_distinguished_name ]
CN = ${HOSTNAME}
O  = Jtron Maintenance RAG

[ v3_req ]
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = @alt_names

[ alt_names ]
${san_lines}
EOF

    openssl req -x509 -newkey rsa:2048 -nodes \
        -keyout "$KEY_FILE" -out "$CERT_FILE" \
        -days 825 -config /tmp/openssl.cnf
    rm /tmp/openssl.cnf
    chmod 600 "$KEY_FILE"
    echo "cert generated at $CERT_FILE"
else
    echo "cert already present at $CERT_FILE — reusing"
fi

exec nginx -g 'daemon off;'
