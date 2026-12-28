# Server build with Ansible

Turns a plain Ubuntu 24.04 server into a GroundsOps server, and keeps it that way. Terraform in `infra/lightsail` creates the machine; these playbooks configure it.

| Playbook | Purpose |
| --- | --- |
| `site.yml` | Build a server, or bring an existing one back in line. Safe to repeat |
| `patch.yml` | Back up, install every update, reboot if needed, wait for `/ready` |
| `restore.yml` | Test the off-site backup, or restore the live database from it |

## What it sets up

- **Base:** packages, AWS CLI, UTC, swap, the deployment account, private application and backup directories.
- **Docker:** installed from Docker's own repository. Containers keep running while the Docker service is updated.
- **Hardening:** key-only SSH for named users, no root sign-in, a firewall that limits SSH to your address, fail2ban, kernel network settings.
- **Patching:** daily security updates, with a reboot at 08:00 UTC when one is needed.
- **Application:** the checkout, deploy key and environment file. Deployments still go through `scripts/deploy-staging.sh`.
- **Monitoring and backups:** the systemd timers for monitoring, the nightly backup and a weekly restore check.

The weekly restore check downloads the newest backup from S3, restores it into a throwaway PostgreSQL container and checks the contents. If that fails, it sends an alert.

## Use

Run it from Linux, macOS or WSL. Ansible does not run on Windows itself.

```bash
pip install ansible
cd infra/ansible
cp inventory.example.ini inventory.ini   # set the address, SSH key and groundsops_ssh_cidrs
ansible-playbook site.yml --limit staging --check --diff
ansible-playbook site.yml --limit staging
```

For a new server, also pass the two files it needs:

```bash
ansible-playbook site.yml --limit staging \
  -e groundsops_deploy_key_src=~/.ssh/groundsops_deploy \
  -e groundsops_env_file_src=~/secrets/groundsops.env.staging
```

Files already on the server are never overwritten. After the first run, register the GitHub runner as the `github-runner` user and start a deployment.

**On a server that is already running**, start with `--check --diff` and read the SSH and firewall changes. Keep a second SSH session open during the first real run. The playbook stops if no allowed user has an SSH key, but it cannot know whether `groundsops_ssh_cidrs` is right.

### Patch

```bash
ansible-playbook patch.yml --limit staging
```

### Restore

```bash
# Test the newest off-site backup. Changes nothing.
ansible-playbook restore.yml --limit staging

# Replace the live database with the backup named by the test.
ansible-playbook restore.yml --limit staging \
  -e restore_backup=groundsops-20260101T071500Z.dump \
  -e restore_confirm=RESTORE_GROUNDSOPS
```

A live restore backs up the current database first. That copy then becomes the newest backup, damage included, so a live restore always needs a backup name.

## Test

```bash
infra/ansible/test/run.sh
```

This starts an Ubuntu container with systemd, connects over SSH, runs `site.yml` twice and checks the result. The second run has to change nothing. It needs Docker, and also runs in GitHub Actions.

| Tested on a throwaway server | Result |
| --- | --- |
| Build, second run with no changes, 15 security and service checks | Passed |
| Full GroundsOps stack started, then backup, restore check and monitor run through systemd | Passed |
| Records overwritten in the live database, then recovered with `restore.yml` | Passed |
| `patch.yml` with the application running | Passed, no reboot was needed |

Not covered by those tests: a real Lightsail server, installing the AWS CLI through snap, the swap file, an actual reboot, and cloning from GitHub with the deploy key. The restore test used an S3-compatible stand-in.

## Known limits

- Docker publishes ports 80 and 443 with its own firewall rules, which ufw does not filter. The Lightsail firewall stays the outer layer.
- Changing `groundsops_ssh_cidrs` adds the new address but does not remove the old rule. Remove it with `ufw delete`.
