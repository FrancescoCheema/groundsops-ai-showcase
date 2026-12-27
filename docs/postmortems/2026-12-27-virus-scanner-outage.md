# Virus scanner outage: uploads failed while every check was green

**Type:** planned drill, on an [isolated copy of staging](README.md#where-the-drills-ran)
**Date:** 27 December 2026
**Impact:** every file upload failed for 2 minutes 21 seconds, with no alert

## Summary

Uploads are scanned by ClamAV before they are stored. When the scanner was stopped, the API refused every upload, as designed. No check noticed. The outage ended only because the drill ended.

## Alert

There was none. The monitor reported this while all uploads were failing:

```text
17:08:00 rc=0 {"event":"staging_monitor","status":"healthy", ... "failures":""}
```

## Timeline

| Time | Event |
| --- | --- |
| 17:06:00 | Fault injected: `docker compose stop clamav` |
| 17:06:02 | First failed upload: `503 File scanning is temporarily unavailable` |
| 17:07:00 | Monitor reports `healthy` |
| 17:08:00 | Monitor reports `healthy` |
| 17:08:05 | `/health` and `/ready` pass, and so does the staging smoke test. Scanner started again |
| 17:08:23 | First successful upload |
| 17:08:26 | Scanner reports healthy |

28 upload attempts in a row failed. Listing files kept working throughout.

## Root cause

The monitor checked a fixed list of containers: `db`, `api` and `web`. The scanner was added to the stack as a required service but never to that list.

Other checks could not catch it either:

- `/ready` covers the database and file storage, not the scanner.
- The smoke test does not sign in, so it never tries an upload.
- The API returned `503` without logging an error. In two minutes of failed uploads there were no `ERROR` lines.

The monitor also had a wider gap. It only asked whether a container was running, so one that was running but failing its health check would have passed.

## Fix

- Add `clamav` to the monitored containers.
- Treat a container that fails its own health check as down, for all four services.
- Add `container_clamav` to the response guide, including what it means for users.
- Add tests for a stopped scanner and for one that is running but unhealthy.

`/ready` was left alone on purpose. It decides whether a deployment succeeded, and most of the product works without the scanner.

## Verification

The same fault after the fix:

```text
17:12:01 200 {"event":"staging_monitor_failed", ... "failures":"container_clamav"}}
```

## What went well

- The API failed safely: no file was stored without being scanned.
- Uploads recovered without restarting the API.

## Follow-up

- [ ] Log an error when the scanner is unreachable, so the cause shows up in the API logs.
- [ ] Add a signed-in upload to the smoke test, so the check covers what users do.
