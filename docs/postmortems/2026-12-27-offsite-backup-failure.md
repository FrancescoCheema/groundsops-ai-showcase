# Off-site backup failure: the backup check was green, the backup was not

**Type:** planned drill, on an [isolated copy of staging](README.md#where-the-drills-ran)
**Date:** 27 December 2026
**Impact:** none for users. Losing the server would have lost every record created since the last good upload

## Summary

The backup destination was changed to a bucket that does not exist, as a typing mistake might do. The backup job created its local file, failed to upload it and exited with an error. The monitor then reported a fresh, healthy backup, because it only looked at the local file.

## Alert

There was none. Five seconds after the failed upload the monitor reported:

```text
17:09:00 rc=0 {"event":"staging_monitor","status":"healthy", ... "backup_age_hours":0,"failures":""}
```

## Timeline

| Time | Event |
| --- | --- |
| 17:03:41 | Last good upload to S3 |
| 17:08:54 | Fault injected: wrong bucket name in `BACKUP_S3_URI`. Backup job started |
| 17:08:55 | Upload fails with `NoSuchBucket`. The job exits with code 1 |
| 17:09:00 | Monitor reports `backup_age_hours: 0`, `healthy` |
| 17:09:05 | Newest S3 backup restored into a scratch database |

The restore showed what the failure would have cost. The live database had 17 uploaded files on record, and the restored copy had none, because all of them were created after the last good upload.

## Root cause

`backup-staging-db.sh` writes the dump locally, then uploads it. `monitor-staging.sh` measured the age of the newest local dump. A failed upload still leaves a fresh local file, so the check passed exactly when it was needed.

The local copy sits on the same disk as the database, so it does not help if the server is lost. Only the S3 copy does, and nothing was checking it.

The job did exit with an error, but nothing was watching for that. The failed systemd unit would only have been found by looking.

## Fix

- The backup job sends a `database_backup_failed` alert as soon as it fails.
- After a successful upload it writes a `.uploaded` marker next to the dump.
- The monitor reports `offsite_backup_age_hours` from that marker and raises `offsite_backup_age` when it is missing or too old. The local check stays.
- Tests cover a failed upload from the backup job through to the monitor.

There are two checks because they catch different things. The alert reports a job that failed. The age check also reports a job that never ran.

## Verification

The same fault after the fix:

```text
17:10:11 200 {"event":"database_backup_failed", ... "detail":{"exit_code":1}}
17:11:00 200 {"event":"staging_monitor_failed", ... "offsite_backup_age_hours":-1,"failures":"offsite_backup_age"}}
```

After the bucket name was corrected, a new backup was uploaded, downloaded from S3 and restored. It contained 40 uploaded files on record, and the monitor went back to `healthy`.

## What went well

- The upload error was specific and pointed straight at the cause.
- The restore worked on the first attempt.

## Follow-up

- [x] Restore the newest S3 backup on a schedule. The marker proves the upload finished, not that the file can be restored. Done on 28 December with `scripts/verify-offsite-backup.sh` and a weekly timer.
