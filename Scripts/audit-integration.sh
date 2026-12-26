#!/bin/bash
# Confronte l'audit à de vrais services volontairement mal configurés, uniquement sur 127.0.0.1 (ports 21xxx).
# Un service absent de la machine est ignoré et signalé.
set -euo pipefail
cd "$(dirname "$0")/.."
D=$(mktemp -d); pids=(); spec=""
trap 'kill "${pids[@]}" 2>/dev/null || true; rm -rf "$D"' EXIT
has() { command -v "$1" >/dev/null || [ -x "/usr/sbin/$1" ] || { echo "ignoré : $1 absent"; return 1; }; }
start() { "$@" >"$D/$(basename "$1").log" 2>&1 & pids+=($!); }
export PATH="$PATH:/usr/sbin"

openssl req -x509 -newkey rsa:2048 -nodes -keyout "$D/k.pem" -out "$D/c.pem" -days 10 -subj /CN=banc.test 2>/dev/null
start openssl s_server -accept 127.0.0.1:21443 -key "$D/k.pem" -cert "$D/c.pem" -www -cipher 'ALL:@SECLEVEL=0' -no_tls1_3 -legacy_renegotiation
spec+=" 21443=tls-old,cert-self,cert-soon"
if openssl s_server -help 2>&1 | grep -q -- -tls1_3; then start openssl s_server -accept 127.0.0.1:21444 -key "$D/k.pem" -cert "$D/c.pem" -www -tls1_3; spec+=" 21444="; fi
if has nginx; then
  mkdir -p "$D/nginx"
  printf 'daemon off;\nmaster_process off;\npid %s/nginx/pid;\nerror_log %s/nginx/log;\nevents {}\nhttp {\naccess_log off;\nclient_body_temp_path %s/nginx/a;\nproxy_temp_path %s/nginx/b;\nfastcgi_temp_path %s/nginx/c;\nuwsgi_temp_path %s/nginx/d;\nscgi_temp_path %s/nginx/e;\nserver { listen 127.0.0.1:21445 ssl; ssl_certificate %s/c.pem; ssl_certificate_key %s/k.pem; return 200 ok; }\n}\n' "$D" "$D" "$D" "$D" "$D" "$D" "$D" "$D" "$D" >"$D/n.conf"
  start nginx -c "$D/n.conf"; spec+=" 21445=cert-self"
fi
mkdir -p "$D/www/.git"; echo "ref: refs/heads/main" >"$D/www/.git/HEAD"
start python3 -m http.server 21080 --bind 127.0.0.1 --directory "$D/www"; spec+=" 21080=http-listing,http-git"
if has sshd; then
  ssh-keygen -q -t rsa -N '' -f "$D/host"; mkdir -p /run/sshd 2>/dev/null || true
  start "$(command -v sshd)" -D -e -f /dev/null -h "$D/host" -p 21022 -o ListenAddress=127.0.0.1 -o PidFile=none -o KexAlgorithms=+diffie-hellman-group14-sha1 -o Ciphers=+aes128-cbc
  spec+=" 21022=ssh-weak"
fi
if has redis-server; then start redis-server --bind 127.0.0.1 --port 6379 --save '' --dir "$D"; spec+=" 6379=redis-open"; fi
# Sans fichier de configuration : écoute locale et accès anonyme, et rien à lire hors des chemins permis par AppArmor.
if has mosquitto; then start mosquitto -p 1883; spec+=" 1883=mqtt-clear,mqtt-anon"; fi
if has vsftpd; then
  mkdir -p "$D/empty" "$D/ftp"; chmod 755 "$D" "$D/ftp" "$D/empty"
  printf 'listen=YES\nlisten_address=127.0.0.1\nlisten_port=21021\nbackground=NO\nanonymous_enable=YES\nanon_root=%s/ftp\nsecure_chroot_dir=%s/empty\n' "$D" "$D" >"$D/v.conf"
  start vsftpd "$D/v.conf"; spec+=" 21021=ftp-clear,ftp-anon"
fi
# Le smbd de macOS n'est pas Samba, malgré son nom.
if has smbd && ! { command -v setsid >/dev/null && smbd -V 2>/dev/null | grep -q '^Version'; }; then
  echo "ignoré : smbd n'est pas Samba"
elif command -v smbd >/dev/null; then
  mkdir "$D/smb"
  printf '[global]\nserver min protocol = NT1\ninterfaces = 127.0.0.1\nbind interfaces only = yes\nsmb ports = 445\nprivate dir = %s/smb\nlock directory = %s/smb\nstate directory = %s/smb\ncache directory = %s/smb\npid directory = %s/smb\nncalrpc dir = %s/smb/n\nlog file = %s/smb/log\n' "$D" "$D" "$D" "$D" "$D" "$D" "$D" >"$D/smb.conf"
  # À l’arrêt, smbd signale tout son groupe : sans session à lui, il arrêtait aussi la machine de test.
  start setsid smbd -F --no-process-group -s "$D/smb.conf"; spec+=" 445=smb1,smb-signing"
fi
if has memcached; then start memcached -u nobody -l 127.0.0.1 -p 11211 -U 0; spec+=" 11211=memcached-open"; fi
if has Xvnc; then start Xvnc :77 -rfbport 21900 -localhost -SecurityTypes None; spec+=" 21900=vnc-open"; fi
# Attend que chaque service réponde : une machine lente dépasse largement trois secondes.
for item in $spec; do
  port=${item%%=*}; ready=
  for _ in $(seq 60); do (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null && { ready=1; break; }; sleep 0.5; done
  [ -n "$ready" ] || { echo "error: le service du port $port n'a pas démarré"; tail -n 5 "$D"/*.log; exit 1; }
done
CW_AUDIT_PORTS="${spec# }" swift test --filter AuditIntegrationTests "$@" || { tail -n 5 "$D"/*.log; exit 1; }
