#!/usr/bin/env bash
set -euo pipefail

# The same scripts run staging and production; production sets GROUNDSOPS_ENV_FILE=.env.production.
env_file="${GROUNDSOPS_ENV_FILE:-.env.staging}"
export GROUNDSOPS_ENV_FILE="$env_file"

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 /absolute/path/to/groundsops.dump" >&2
  exit 2
fi
dump_path="$1"
[[ -f "$dump_path" ]] || { echo "Backup not found: $dump_path" >&2; exit 2; }
[[ "${CONFIRM_RESTORE:-}" == "RESTORE_GROUNDSOPS" ]] || {
  echo "Set CONFIRM_RESTORE=RESTORE_GROUNDSOPS to confirm this destructive restore." >&2
  exit 2
}

cd /opt/groundsops/app

# sudo drops the environment, and docker-compose.staging.yml then falls back to .env.staging.
compose() {
  sudo GROUNDSOPS_ENV_FILE="$env_file" docker compose --env-file "$env_file" -f docker-compose.staging.yml "$@"
}

sha_file="$dump_path.sha256"
[[ ! -f "$sha_file" ]] || sha256sum --check "$sha_file"
compose stop api
compose exec -T db dropdb -U groundsops --if-exists groundsops
compose exec -T db createdb -U groundsops groundsops
# Copy the dump in rather than streaming it over `exec` stdin, which can end early.
container_dump="/tmp/groundsops-restore.dump"
compose cp "$dump_path" "db:$container_dump"
compose exec -T db pg_restore -U groundsops -d groundsops --no-owner --no-acl "$container_dump" </dev/null
compose exec -T db rm -f "$container_dump" </dev/null
compose run --rm api alembic upgrade head
compose up -d api
echo "Restore completed. Verify /ready and the business workflow immediately."
