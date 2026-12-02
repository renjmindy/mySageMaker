#!/usr/bin/env bash
#
# Daily Postgres dump for the Jtron Maintenance RAG database.
#
# INACTIVE by default — no cron is installed. Enable only after an off-host
# target (NAS, remote server, cloud bucket mount) is mounted and BACKUP_DIR
# is set to a path on it. Backing up to the same disk Postgres lives on is
# NOT a backup — the script refuses if BACKUP_DIR is unset.
#
# To activate once the NAS is mounted, see scripts/jtron-rag-backup.cron.example.

set -euo pipefail

: "${BACKUP_DIR:?BACKUP_DIR not set — refusing to back up to the local disk}"
: "${COMPOSE_DIR:=/home/jtron/mySageMaker/GenAI/RAG/jtron-maintenance-rag/backend}"
: "${RETENTION_DAYS:=30}"

mkdir -p "$BACKUP_DIR"
stamp=$(date +%Y%m%d-%H%M%S)
dump_file="$BACKUP_DIR/jtron-${stamp}.sql.gz"

cd "$COMPOSE_DIR"
docker compose exec -T postgres pg_dump -U jtron -d jtron | gzip -c > "$dump_file"

if [ ! -s "$dump_file" ]; then
    echo "[$(date -Is)] backup FAILED: $dump_file is empty" >&2
    rm -f "$dump_file"
    exit 1
fi

find "$BACKUP_DIR" -maxdepth 1 -name 'jtron-*.sql.gz' -mtime +"$RETENTION_DAYS" -delete

echo "[$(date -Is)] backup OK: $dump_file ($(du -h "$dump_file" | cut -f1))"
