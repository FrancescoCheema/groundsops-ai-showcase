# Postmortems

Three failures caused on purpose on 27 December 2026, to find out whether the monitoring would notice. Twice it did not, and once it noticed but could not tell anyone.

| Drill | What users saw | Did the alert work? | Fix |
| --- | --- | --- | --- |
| [Database outage](2026-12-27-database-outage.md) | Every request failed | Detected, but the alert was rejected | Valid alert payload, delivery failures logged |
| [Virus scanner outage](2026-12-27-virus-scanner-outage.md) | Every upload failed | No, all checks stayed green | Monitor checks the scanner and container health |
| [Off-site backup failure](2026-12-27-offsite-backup-failure.md) | Nothing | No, the backup check stayed green | Immediate alert, and a separate off-site age check |

After the fixes, all three drills were repeated. Each one produced an alert that was delivered.

## Where the drills ran

On an isolated copy of the staging stack, built from `docker-compose.staging.yml` with the same scripts, database, virus scanner and Caddy proxy. No real customer data was involved. The hosted staging and production servers were not touched.

Differences from the hosted staging server:

- An S3-compatible stand-in replaced Amazon S3, and development sign-in replaced Cognito.
- The monitor ran every 60 seconds from a loop. On the server a systemd timer runs it every five minutes, so detection there can take up to five minutes.
- Alerts went to a local webhook receiver that answers `400` to anything that is not valid JSON.
- Container images were built without the operating system upgrade step in the Dockerfile.

A synthetic user uploaded a file and listed files every five seconds, which is where the impact figures come from. All times are UTC. Log lines are copied from the drills, and long ones are shortened with `...`.
