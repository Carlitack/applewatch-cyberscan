#!/bin/bash
# Démarre un sshd jetable sur 127.0.0.1 puis lance les tests d'intégration SSH contre lui.
# Usage : Scripts/ssh-integration.sh [options de swift test]
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d); port=${CW_SSH_PORT:-22422}
ssh-keygen -q -t ed25519 -N '' -f "$dir/host"
ssh-keygen -q -t ed25519 -N '' -f "$dir/user"
cp "$dir/user.pub" "$dir/authorized_keys"; chmod 600 "$dir/authorized_keys"
cat > "$dir/config" <<C
Port $port
ListenAddress 127.0.0.1
HostKey $dir/host
AuthorizedKeysFile $dir/authorized_keys
PidFile $dir/pid
PasswordAuthentication no
KbdInteractiveAuthentication no
StrictModes no
PermitRootLogin prohibit-password
C
[ "$(uname)" = Linux ] && [ "$(id -u)" = 0 ] && mkdir -p /run/sshd
"$(command -v sshd || echo /usr/sbin/sshd)" -D -f "$dir/config" -E "$dir/log" &
pid=$!
trap 'kill $pid 2>/dev/null || true; rm -rf "$dir"' EXIT
sleep 1
export CW_SSH_PORT=$port CW_SSH_USER=$(id -un) CW_SSH_KEY="$dir/user"
CW_SSH_FINGERPRINT=$(ssh-keygen -lf "$dir/host.pub" | awk '{print $2}'); export CW_SSH_FINGERPRINT
swift test --filter SSHIntegrationTests "$@" || { cat "$dir/log"; exit 1; }
