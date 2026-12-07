#!/usr/bin/env bash
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "请用 root 运行" >&2
  exit 1
fi

src="$(cd "$(dirname "$0")" && pwd)"

apt-get update
apt-get install -y postgresql-18 curl

if ! id mclub >/dev/null 2>&1; then
  useradd --system --home-dir /srv/maintclub --shell /usr/sbin/nologin mclub
fi

install -d -o mclub -g mclub -m 0750 \
  /srv/maintclub \
  /srv/maintclub/releases \
  /srv/maintclub/uploads

install -d -m 0755 /etc/mclub
if [ ! -f /etc/mclub/mclub.env ]; then
  install -m 0640 -o root -g mclub "$src/mclub.env.example" /etc/mclub/mclub.env
fi

if ! runuser -u postgres -- psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='mclub'" | grep -q 1; then
  runuser -u postgres -- createuser --no-superuser --no-createdb --no-createrole mclub
fi
if ! runuser -u postgres -- psql -tAc "SELECT 1 FROM pg_database WHERE datname='mclub'" | grep -q 1; then
  runuser -u postgres -- createdb --owner=mclub mclub
fi
if ! runuser -u postgres -- psql -tAc "SELECT 1 FROM pg_database WHERE datname='mclub_dev'" | grep -q 1; then
  runuser -u postgres -- createdb --owner=mclub mclub_dev
fi

pgconf="$(find /etc/postgresql -type d -path '*/main/conf.d' | sort | tail -n 1)"
if [ -z "$pgconf" ]; then
  echo "找不到 PostgreSQL conf.d" >&2
  exit 1
fi
install -m 0644 "$src/postgresql-mclub.conf" "$pgconf/90-mclub.conf"
systemctl restart postgresql

install -m 0644 "$src/mclub.service" /etc/systemd/system/mclub.service
systemctl disable --now mclub-backup.timer mclub-backup.service 2>/dev/null || true
rm -f \
  /etc/systemd/system/mclub-backup.service \
  /etc/systemd/system/mclub-backup.timer \
  /usr/local/sbin/mclub-backup
rm -rf /srv/maintclub/backups
systemctl daemon-reload
systemctl enable mclub

if dpkg -s nginx >/dev/null 2>&1 || dpkg -s nginx-core >/dev/null 2>&1; then
  systemctl disable --now nginx || true
fi
apt-get install -y caddy
install -d -m 0755 /etc/caddy
install -m 0644 "$src/Caddyfile" /etc/caddy/Caddyfile
caddy validate --config /etc/caddy/Caddyfile
systemctl enable caddy
systemctl restart caddy
purge=()
for pkg in nginx nginx-core nginx-common nginx-extras; do
  if dpkg -s "$pkg" >/dev/null 2>&1; then
    purge+=("$pkg")
  fi
done
if [ "${#purge[@]}" -gt 0 ]; then
  apt-get purge -y "${purge[@]}"
  apt-get autoremove -y
fi
rm -f \
  /etc/nginx/sites-enabled/mclub \
  /etc/nginx/sites-available/mclub \
  /etc/nginx/snippets/mclub-proxy.conf \
  /etc/nginx/conf.d/mclub-limit.conf

echo "安装完成. 接下来用 deploy.sh 发布二进制."
echo "请再确认: 未启用 amd64v3, 已设置交换分区, SSH 只允许密钥, ufw 只开放 22 和 80, 时间同步已开启."
