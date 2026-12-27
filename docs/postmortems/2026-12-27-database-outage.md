# Database outage: the alert was sent but never accepted

**Type:** planned drill, on an [isolated copy of staging](README.md#where-the-drills-ran)
**Date:** 27 December 2026
**Impact:** every request that needed the database failed for 1 minute 40 seconds

## Summary

The database container was stopped. The monitor detected it within two seconds, because a run happened to be due. It then posted an alert that the webhook receiver rejected as invalid JSON. The monitor ignored that error, so on a real server nobody would have been notified by the webhook.

## Alert

What the receiver logged. Note the third closing brace at the end:

```text
17:04:00 400 {"event":"staging_monitor_failed", ... "failures":"container_db,public_readiness"}}}   <- Extra data: line 1 column 207 (char 206)
```

## Timeline

| Time | Event |
| --- | --- |
| 17:03:58 | Fault injected: `docker compose stop db` |
| 17:04:00 | Monitor reports `container_db,public_readiness`. Webhook answers `400` |
| 17:04:02 | First failed user request, `500` |
| 17:05:01 | Second alert, also rejected with `400` |
| 17:05:39 | `/health` still returns `200`, `/ready` returns `not_ready`. Database started again |
| 17:05:42 | First successful user request |
| 17:05:45 | `/ready` confirmed healthy |

All 20 upload attempts during the outage failed. The API reconnected by itself and did not need a restart.

## Root cause

The outage itself was injected. The real defect was in `scripts/alert-staging.sh`:

```bash
detail="${2:-{}}"
```

This looks like "use the second argument, or `{}` if it is empty". Bash ends the expansion at the first closing brace, so the default is `{` and the last `}` is ordinary text. When an argument is passed, that brace is added to the end of it:

```text
$ bash -c 'd="${1:-{}}"; echo "$d"' _ '{"a":1}'
{"a":1}}
```

With no argument the result is a correct `{}`, which made the line look right.

Two things kept it hidden:

- `monitor-staging.sh` calls the alert script with `|| true`, so a rejected alert left no clear trace.
- Nothing tested the payload. A receiver that does not validate JSON would have accepted it.

## Fix

- Build the default without a brace inside the expansion.
- When delivery fails, write `Alert delivery failed for event ...` to the system log.
- Add tests that parse the exact payload as JSON.

## Verification

The same fault after the fix:

```text
17:13:00 200 {"event":"staging_monitor_failed", ... "failures":"container_db,public_readiness"}}
```

## What went well

- Detection was correct and named the right container.
- The scheduled GitHub `Monitor staging` check is a separate path. It did not run in this drill, but it would have failed on the server because it reads the same `/ready` endpoint.

## Follow-up

- [ ] Run `scripts/test-alert-delivery.sh` on the hosted server and confirm the message arrives. Some services also require specific fields, such as `text` for Slack.
