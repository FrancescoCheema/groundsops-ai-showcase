# GroundsOps staging observability

## Signals

- FastAPI emits JSON request-completion logs with request ID, method, path,
  status, latency, and environment. Query strings and request bodies are not
  logged.
- Docker JSON logs rotate at 10 MB with three files retained per container.
- `groundsops-monitor.timer` checks disk, memory, container state and health
  (including the virus scanner), public readiness, and the age of the newest
  local and off-site backups every five minutes.
- A failed backup sends a `database_backup_failed` alert immediately.
- `groundsops-backup.timer` creates an encrypted PostgreSQL backup every day.
- `groundsops-restore-check.timer` restores the newest off-site backup into a
  throwaway database every week and sends `offsite_restore_check_failed` if it
  cannot.
- `Monitor staging` checks public readiness from a GitHub-hosted runner every
  fifteen minutes.
- Lightsail alarms cover host status checks, sustained CPU, and low burst
  capacity and notify the configured regional email contact.

## Useful commands

```bash
sudo systemctl status groundsops-monitor.timer groundsops-backup.timer
sudo systemctl list-timers --all | grep groundsops
sudo journalctl -u groundsops-monitor.service --since today
sudo journalctl -t groundsops-monitor --since today
sudo systemctl start groundsops-monitor.service
sudo systemctl start groundsops-backup.service
docker compose --env-file .env.staging -f docker-compose.staging.yml logs --tail=100 api
```

## Response guide

- `disk_usage`: inspect `df -h`, Docker images, and `/opt/groundsops/backups`.
- `memory_usage`: inspect `free -h` and `docker stats --no-stream`.
- `backup_age`: run the backup service and verify the S3 upload.
- `offsite_backup_age` or `database_backup_failed`: the newest dump did not reach
  S3. Check `BACKUP_S3_URI`, the bucket and the access key, then run the backup
  service.
- `offsite_restore_check_failed`: run `scripts/verify-offsite-backup.sh` by hand
  to see the reason. Until it passes, assume there is no usable off-site backup.
- `container_*`: inspect Compose status and the affected container logs. With
  `container_clamav`, every file upload is being refused.
- `public_readiness`: inspect API/database health, Caddy, DNS, and TLS.
- Lightsail status-check alarm: inspect the AWS console before rebooting.
- High CPU or low burst capacity: inspect container load and consider moving
  to a larger Lightsail bundle if sustained.

Failure drills and what they changed are in [postmortems](postmortems/README.md).

Never delete the newest verified backup while investigating an incident.
