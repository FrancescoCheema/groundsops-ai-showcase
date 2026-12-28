#!/usr/bin/env bash
# Build a throwaway server in a container, run site.yml twice and check the result.
# The second run must change nothing.
#
# KEEP=1 leaves the server running. TEST_IMAGE uses an image that is already built.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
repo_root="$(git rev-parse --show-toplevel)"
name="groundsops-ansible-test"
work="$(mktemp -d)"

cleanup() {
  if [[ -n "${KEEP:-}" ]]; then
    echo "Server $name was left running. SSH key and inventory: $work"
  else
    docker rm --force --volumes "$name" >/dev/null 2>&1 || true
    rm -rf "$work"
  fi
}
trap cleanup EXIT

image="${TEST_IMAGE:-}"
if [[ -z "$image" ]]; then
  image="$name"
  docker build --quiet --tag "$image" test >/dev/null
fi

# The server clones the commit under test, not whatever is on GitHub.
git clone --quiet --bare "$repo_root" "$work/repo.git"
git -C "$work/repo.git" branch --force under-test "$(git -C "$repo_root" rev-parse HEAD)"
chmod -R a+rX "$work"

docker rm --force --volumes "$name" >/dev/null 2>&1 || true
docker run --detach --privileged --name "$name" --hostname "$name" \
  --tmpfs /run --tmpfs /run/lock --volume "$work/repo.git:/srv/repo.git:ro" "$image" >/dev/null

ssh-keygen -q -t ed25519 -N '' -f "$work/key"
docker exec --interactive "$name" sh -c \
  'cd /home/ubuntu/.ssh && cat >authorized_keys && chown ubuntu:ubuntu authorized_keys && chmod 600 authorized_keys' <"$work/key.pub"
address="$(docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' "$name")"
gateway="$(docker inspect -f '{{.NetworkSettings.Networks.bridge.Gateway}}' "$name")"

cp "$repo_root/.env.staging.example" "$work/env"
cat >"$work/inventory.ini" <<INVENTORY
[staging]
$name ansible_host=$address ansible_user=ubuntu ansible_ssh_private_key_file=$work/key ansible_ssh_common_args="-o UserKnownHostsFile=$work/known_hosts -o StrictHostKeyChecking=accept-new"

[staging:vars]
groundsops_ssh_cidrs=["$gateway/32"]
groundsops_repo=/srv/repo.git
groundsops_branch=under-test
groundsops_env_file_src=$work/env
# A container cannot turn on swap.
groundsops_swap_mb=0
INVENTORY

for _ in {1..30}; do
  docker exec "$name" systemctl is-active --quiet ssh && break
  sleep 1
done

echo "== First run"
ansible-playbook -i "$work/inventory.ini" site.yml
echo "== Second run"
ansible-playbook -i "$work/inventory.ini" site.yml | tee "$work/second.log"
grep -qE 'changed=0 .*failed=0' "$work/second.log" || { echo "The second run changed something." >&2; exit 1; }

echo "== Checks"
on_server() { docker exec "$name" "$@"; }
check() {
  local label="$1"
  shift
  if "$@" >/dev/null 2>&1; then echo "ok    $label"; else echo "FAIL  $label" >&2; failed=1; fi
}
# Read everything first: grep -q stops at the first match, and pipefail would then
# report the interrupted sshd as a failure.
sshd_settings="$(on_server sshd -T)"
sshd_has() { grep -qix "$1" <<<"$sshd_settings"; }
failed=0

check "root cannot sign in" sshd_has "permitrootlogin no"
check "passwords are refused" sshd_has "passwordauthentication no"
check "only the allowed user can sign in" sshd_has "allowusers ubuntu"
check "key sign-in still works" ssh -i "$work/key" -o UserKnownHostsFile="$work/known_hosts" -o BatchMode=yes "ubuntu@$address" true
check "firewall is on" sh -c "docker exec $name ufw status | grep -q 'Status: active'"
check "SSH is limited to the allow list" sh -c "docker exec $name ufw status | grep -E '^22/tcp +ALLOW +$gateway'"
check "fail2ban watches SSH" on_server fail2ban-client status sshd
check "automatic updates are on" sh -c "docker exec $name apt-config dump | grep -q 'Unattended-Upgrade \"1\"'"
check "Docker works" on_server docker compose version
check "deploy user can use Docker" on_server runuser -u github-runner -- docker ps
check "backups are private" sh -c "docker exec $name stat -c %a /opt/groundsops/backups | grep -qx 2770"
check "secrets are private" sh -c "docker exec $name stat -c %a /opt/groundsops/app/.env.staging | grep -qx 640"
for timer in monitor backup restore-check; do
  check "$timer timer is scheduled" on_server systemctl is-active "groundsops-$timer.timer"
done
exit "$failed"
