#!/usr/bin/env bash
set -euo pipefail
event="${1:-groundsops_alert}"
# Not "${2:-{}}": bash ends that at the first brace and appends the second one to every
# payload, which strict webhook receivers reject as invalid JSON.
detail="${2:-}"
[[ -n "$detail" ]] || detail='{}'
payload="$(printf '{\"event\":\"%s\",\"host\":\"%s\",\"detail\":%s}' "$event" "$(hostname)" "$detail")"
logger --tag groundsops-alert -- "$payload"
if [[ -n "${ALERT_WEBHOOK_URL:-}" ]]; then
  if ! curl --fail --silent --show-error --max-time 15 -H 'Content-Type: application/json' -d "$payload" "$ALERT_WEBHOOK_URL" >/dev/null; then
    logger --tag groundsops-alert -- "Alert delivery failed for event $event"
    echo "Alert delivery failed for event $event" >&2
    exit 1
  fi
fi

