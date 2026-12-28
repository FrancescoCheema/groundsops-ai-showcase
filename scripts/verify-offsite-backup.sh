#!/usr/bin/env bash
# Prove that the off-site backup can be restored: download it from S3, restore it into
# a throwaway PostgreSQL container and check the contents. The live database is not touched.
#
# Usage: verify-offsite-backup.sh [groundsops-<timestamp>.dump]   (default: the newest)
set -euo pipefail

# The same scripts run staging and production; production sets GROUNDSOPS_ENV_FILE=.env.production.
env_file="${GROUNDSOPS_ENV_FILE:-.env.staging}"
export GROUNDSOPS_ENV_FILE="$env_file"

project_dir="${GROUNDSOPS_DIR:-/opt/groundsops/app}"
max_age_hours="${GROUNDSOPS_BACKUP_MAX_AGE_HOURS:-30}"
object="${1:-}"
cd "$project_dir"

set -a
# shellcheck disable=SC1090
source "$env_file"
set +a

work_dir="$(mktemp -d)"
container=""
finish() {
  local exit_code=$?
  [[ -z "$container" ]] || docker rm --force --volumes "$container" >/dev/null 2>&1 || true
  rm -rf "$work_dir"
  if (( exit_code != 0 )); then
    "$project_dir/scripts/alert-staging.sh" "offsite_restore_check_failed" "{\"exit_code\":$exit_code}" || true
  fi
}
trap finish EXIT

s3() {
  AWS_ACCESS_KEY_ID="$S3_ACCESS_KEY_ID" \
  AWS_SECRET_ACCESS_KEY="$S3_SECRET_ACCESS_KEY" \
  AWS_DEFAULT_REGION="$AWS_REGION" \
    aws s3 "$@"
}

if [[ -z "$object" ]]; then
  object="$(s3 ls "$BACKUP_S3_URI/" | awk '$4 ~ /^groundsops-[0-9TZ]+\.dump$/ {print $4}' | sort | tail -1)"
  [[ -n "$object" ]] || { echo "No backup found in $BACKUP_S3_URI" >&2; exit 1; }

  # The timestamp in the name is when the dump was taken.
  stamp="${object#groundsops-}"
  taken="$(date -u -d "${stamp:0:8} ${stamp:9:2}:${stamp:11:2}:${stamp:13:2}" +%s)"
  age_hours="$(( ($(date +%s) - taken) / 3600 ))"
  if (( age_hours > max_age_hours )); then
    echo "The newest off-site backup, $object, is $age_hours hours old." >&2
    exit 1
  fi
fi

s3 cp --only-show-errors "$BACKUP_S3_URI/$object" "$work_dir/backup.dump"

# Same PostgreSQL image as the live database.
image="$(docker compose --env-file "$env_file" -f docker-compose.staging.yml config --format json |
  python3 -c 'import json, sys; print(json.load(sys.stdin)["services"]["db"]["image"])')"
container="$(docker run --detach --network none --memory 512m \
  --env POSTGRES_USER=groundsops --env POSTGRES_HOST_AUTH_METHOD=trust "$image")"

# PostgreSQL only accepts TCP connections once its first-time setup has finished.
for _ in {1..60}; do
  docker exec "$container" pg_isready --quiet --host 127.0.0.1 --username groundsops && break
  sleep 1
done

docker cp "$work_dir/backup.dump" "$container:/tmp/backup.dump" >/dev/null
docker exec "$container" pg_restore --username groundsops --dbname groundsops \
  --no-owner --no-acl --exit-on-error /tmp/backup.dump

query() { docker exec "$container" psql --username groundsops --no-align --tuples-only --command "$1"; }
tables="$(query "select count(*) from information_schema.tables where table_schema = 'public'")"
revision="$(query "select version_num from alembic_version")"
organizations="$(query "select count(*) from organizations")"
if (( tables == 0 )) || [[ -z "$revision" ]]; then
  echo "$object restored without the application tables." >&2
  exit 1
fi

message="{\"event\":\"offsite_restore_check\",\"status\":\"passed\",\"backup\":\"$object\",\"schema\":\"$revision\",\"tables\":$tables,\"organizations\":$organizations}"
logger --tag groundsops-restore-check -- "$message"
echo "$message"
