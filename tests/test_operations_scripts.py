"""Regression tests for the server scripts, from the failure drills in docs/postmortems."""

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).resolve().parent.parent / "scripts"

pytestmark = pytest.mark.skipif(
    sys.platform != "linux" or shutil.which("bash") is None,
    reason="server scripts need bash and GNU tools",
)


def write_stub(directory: Path, name: str, body: str) -> None:
    path = directory / name
    path.write_text(f"#!/usr/bin/env bash\n{body}\n")
    path.chmod(0o755)


@pytest.fixture
def server(tmp_path):
    """A fake server directory with stubbed docker, curl, aws and logger commands."""
    project = tmp_path / "app"
    stubs = tmp_path / "bin"
    backups = tmp_path / "backups"
    for directory in (project / "scripts", stubs, backups):
        directory.mkdir(parents=True)
    for script in ("alert-staging.sh", "monitor-staging.sh", "backup-staging-db.sh"):
        shutil.copy(SCRIPTS / script, project / "scripts" / script)
        (project / "scripts" / script).chmod(0o755)
    (project / ".env.staging").write_text(
        "S3_ACCESS_KEY_ID=x\nS3_SECRET_ACCESS_KEY=x\nAWS_REGION=x\nBACKUP_S3_URI=s3://x\n"
    )
    write_stub(stubs, "logger", "exit 0")
    # Webhook posts are saved so the tests can read the exact payload.
    write_stub(
        stubs,
        "curl",
        'while (( $# )); do [[ "$1" == "-d" ]] && printf "%s\\n" "$2" >>"$ALERTS"; shift; done',
    )
    write_stub(stubs, "aws", 'exit "${AWS_EXIT:-0}"')
    write_stub(
        stubs,
        "docker",
        """
if [[ "$1" == "inspect" ]]; then
  if [[ "${@: -1}" == "id-${BROKEN_SERVICE:-none}" ]]; then echo "$BROKEN_STATE"; exit; fi
  echo "running healthy"
elif [[ " $* " == *" ps -q "* ]]; then echo "id-${@: -1}"
elif [[ " $* " == *" ps "* ]]; then echo "id-db"
elif [[ " $* " == *" stat "* ]]; then echo 5
elif [[ " $* " == *" cp "* ]]; then printf 'dump\\n' >"${@: -1}"
fi
""",
    )

    alerts = tmp_path / "alerts.txt"
    alerts.touch()

    def run(script: str, *args: str, **extra: str):
        env = {
            "PATH": f"{stubs}:{os.environ['PATH']}",
            "HOME": str(tmp_path),
            "ALERTS": str(alerts),
            "ALERT_WEBHOOK_URL": "https://alerts.example.com",
            "APP_DOMAIN": "staging.example.com",
            "GROUNDSOPS_DIR": str(project),
            "GROUNDSOPS_BACKUP_DIR": str(backups),
            "GROUNDSOPS_DISK_THRESHOLD_PERCENT": "101",
            "GROUNDSOPS_MEMORY_THRESHOLD_PERCENT": "101",
            **extra,
        }
        result = subprocess.run(
            [str(project / "scripts" / script), *args],
            env=env,
            capture_output=True,
            text=True,
            timeout=30,
        )
        return result, [json.loads(line) for line in alerts.read_text().splitlines()]

    return run


@pytest.mark.parametrize("detail", [[], ['{"severity":"test"}']])
def test_alert_payload_is_valid_json(server, detail):
    result, alerts = server("alert-staging.sh", "drill", *detail)

    assert result.returncode == 0, result.stderr
    assert alerts[0]["event"] == "drill"
    assert alerts[0]["detail"] == (json.loads(detail[0]) if detail else {})


def test_monitor_is_healthy_after_a_successful_backup(server):
    backup, _ = server("backup-staging-db.sh")
    assert backup.returncode == 0, backup.stderr

    result, alerts = server("monitor-staging.sh")

    assert result.returncode == 0, result.stdout
    assert alerts == []


@pytest.mark.parametrize("state", ["exited unhealthy", "running unhealthy"])
def test_monitor_reports_a_broken_virus_scanner(server, state):
    server("backup-staging-db.sh")

    result, alerts = server("monitor-staging.sh", BROKEN_SERVICE="clamav", BROKEN_STATE=state)

    assert result.returncode == 1
    assert alerts[0]["detail"]["failures"] == "container_clamav"


def test_failed_upload_alerts_and_keeps_the_monitor_unhealthy(server):
    backup, alerts = server("backup-staging-db.sh", AWS_EXIT="1")

    assert backup.returncode == 1
    assert alerts[0]["event"] == "database_backup_failed"

    monitor, alerts = server("monitor-staging.sh")

    assert monitor.returncode == 1
    # The local dump exists, so only the off-site check can catch this.
    assert alerts[-1]["detail"]["failures"] == "offsite_backup_age"
