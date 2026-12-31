#!/bin/bash
# 在一台全新的 Ubuntu 24.04 上安装或更新服务器。用 root 运行，可以重复运行。
# 用法：DOMAIN=域名 APPLE=App的Bundle ID GOOGLE=客户端ID CONTACT=联系方式 [STORE=Azure存储账号] setup.sh
# APPLE、GOOGLE、CONTACT 漏填时沿用服务器上原来的，填 - 表示不要。APPLE 要和正式版 App 的一致，否则 Apple 登录一律失败。
# 填了 STORE，每天的备份会同步到那里的 backup 容器，这台机器的托管身份要有写入权限。
set -euo pipefail
umask 022
: "${DOMAIN:?}" "${GOOGLE:=}" "${CONTACT:=}" "${APPLE:=}" "${STORE:=}" "${ENV_FILE:=/etc/gymgang.env}"
REPO=${REPO:-https://github.com/hebiao064/GymGang.git}
REMOTE=https://$STORE.blob.core.windows.net/backup

# 先把配置定下来，有问题就在动这台机器之前停下
value() {
  if [ "$2" = - ]; then return; fi
  if [ -n "$2" ] || [ ! -f "$ENV_FILE" ]; then echo "$2"; else sed -n "s/^$1=//p" "$ENV_FILE" | tail -n 1; fi
}
NEW_APPLE=$(value APPLE_AUDIENCES "$APPLE") NEW_GOOGLE=$(value GOOGLE_AUDIENCES "$GOOGLE") NEW_CONTACT=$(value CONTACT "$CONTACT")
if [ -z "$NEW_APPLE" ] && [ "$APPLE" != - ]; then echo "没有填 APPLE（App 的 Bundle ID），Apple 登录会一律失败。不提供 Apple 登录就填 -。什么都没有改"; exit 1; fi
if [ -z "$NEW_APPLE$NEW_GOOGLE" ]; then echo "APPLE 和 GOOGLE 至少要填一个，不然谁都登录不了。什么都没有改"; exit 1; fi
# 自己加过的几行（例如撤销 Apple 授权的密钥）照留
OTHERS=$(if [ -f "$ENV_FILE" ]; then grep -vE '^(NODE_ENV|HOST|PORT|TRUST_PROXY|DATA_DIR|GOOGLE_AUDIENCES|APPLE_AUDIENCES|CONTACT)=' "$ENV_FILE" || true; fi)
configure() (
  umask 027
  cat > "$ENV_FILE" <<EOF
NODE_ENV=production
HOST=127.0.0.1
PORT=8787
TRUST_PROXY=1
DATA_DIR=/var/lib/gymgang
GOOGLE_AUDIENCES=$NEW_GOOGLE
APPLE_AUDIENCES=$NEW_APPLE
CONTACT=$NEW_CONTACT
$OTHERS
EOF
)
# 测试用：只写配置，不安装
if [ -n "${ONLY_CONFIG:-}" ]; then configure; exit; fi

export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -yq git curl gpg ca-certificates debian-keyring debian-archive-keyring apt-transport-https unattended-upgrades
if ! command -v node >/dev/null; then
  curl -fsSL https://deb.nodesource.com/gpgkey/nodesource.gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/nodesource.gpg
  echo "deb [signed-by=/usr/share/keyrings/nodesource.gpg] https://deb.nodesource.com/node_24.x nodistro main" > /etc/apt/sources.list.d/nodesource.list
fi
if ! command -v caddy >/dev/null; then
  curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt > /etc/apt/sources.list.d/caddy-stable.list
fi
if [ -n "$STORE" ] && ! command -v azcopy >/dev/null; then
  curl -fsSL https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor --yes -o /usr/share/keyrings/microsoft.gpg
  echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/microsoft.gpg] https://packages.microsoft.com/ubuntu/24.04/prod noble main" > /etc/apt/sources.list.d/microsoft.list
fi
apt-get update -q
apt-get install -yq nodejs caddy ${STORE:+azcopy}
id gymgang >/dev/null 2>&1 || useradd --system --home-dir /var/lib/gymgang --shell /usr/sbin/nologin gymgang
install -d -o gymgang -g gymgang -m 700 /var/lib/gymgang /var/backups/gymgang
# 新程序启动时可能会升级数据库，旧程序之后就打不开了。所以换代码之前先用旧代码备份，失败就停
if [ -f /etc/systemd/system/gymgang-backup.service ] && ls /var/lib/gymgang/*.db >/dev/null 2>&1; then
  systemctl start gymgang-backup || { journalctl -u gymgang-backup -n 30 --no-pager; exit 1; }
  SAVED=$(find /var/backups/gymgang/db -name '*.db' -size +0 -mmin -5 | sort | tail -n 1)
  [ -n "$SAVED" ] || { echo "没有生成新的备份，先不更新"; exit 1; }
  echo "更新前的备份：$SAVED"
fi
if [ -d /opt/gymgang/.git ]; then git -C /opt/gymgang fetch -q --depth 1 origin main && git -C /opt/gymgang reset -q --hard origin/main
else git clone -q --depth 1 "$REPO" /opt/gymgang; fi

configure
cat > /etc/systemd/system/gymgang.service <<'EOF'
[Unit]
Description=GymGang server
After=network-online.target
Wants=network-online.target
[Service]
User=gymgang
EnvironmentFile=/etc/gymgang.env
WorkingDirectory=/opt/gymgang/Server
ExecStart=/usr/bin/node src/main.ts
Restart=always
RestartSec=3
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=/var/lib/gymgang
# 网页服务拿不到这台机器的 Azure 身份，也就碰不到备份
IPAddressDeny=169.254.169.254
[Install]
WantedBy=multi-user.target
EOF
# 每天备份一次。隐私政策写的是最多保留 30 天：这里留 21 天，存储里删掉的还能找回 7 天
cat > /etc/systemd/system/gymgang-backup.service <<EOF
[Unit]
Description=GymGang backup
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
User=gymgang
EnvironmentFile=/etc/gymgang.env
Environment=BACKUP_DAYS=21 HOME=/tmp AZCOPY_AUTO_LOGIN_TYPE=MSI
PrivateTmp=yes
WorkingDirectory=/opt/gymgang/Server
ExecStart=/usr/bin/node src/backup.ts /var/backups/gymgang
${STORE:+ExecStart=/usr/bin/azcopy sync /var/backups/gymgang $REMOTE --delete-destination=true --log-level=ERROR --output-level=essential}
EOF
cat > /etc/systemd/system/gymgang-backup.timer <<'EOF'
[Unit]
Description=Daily GymGang backup
[Timer]
OnCalendar=*-*-* 10:00:00 UTC
Persistent=true
[Install]
WantedBy=timers.target
EOF
cat > /etc/caddy/Caddyfile <<EOF
$DOMAIN {
	encode gzip
	reverse_proxy 127.0.0.1:8787
}
EOF
systemctl daemon-reload
systemctl enable -q gymgang caddy
systemctl restart gymgang
systemctl reload-or-restart caddy
for i in $(seq 20); do
  curl -fsS http://127.0.0.1:8787/healthz && echo && break
  [ "$i" -lt 20 ] || { journalctl -u gymgang -n 30 --no-pager; exit 1; }
  sleep 1
done

# 换了新机器时，先把存储里已有的备份取回来，否则第一次同步会把它们当成多余的删掉
if [ -n "$STORE" ] && [ ! -e /etc/gymgang.fetched ]; then
  remote() { runuser -u gymgang -- env HOME=/tmp/gymgang-fetch AZCOPY_AUTO_LOGIN_TYPE=MSI azcopy "$@"; }
  install -d -o gymgang -g gymgang -m 700 /tmp/gymgang-fetch
  # 刚给的权限要等几分钟才生效
  for i in $(seq 40); do
    FOUND=$(remote list "$REMOTE" 2>&1) && break
    [ "$i" -lt 40 ] || { echo "$FOUND"; echo "连不上备份存储"; exit 1; }
    sleep 15
  done
  if grep -q 'Content Length' <<< "$FOUND"; then remote sync "$REMOTE" /var/backups/gymgang --log-level=ERROR --output-level=essential; fi
  rm -rf /tmp/gymgang-fetch
  touch /etc/gymgang.fetched
fi
# 马上备份一次，有问题现在就能看到
systemctl start gymgang-backup || { journalctl -u gymgang-backup -n 30 --no-pager; exit 1; }
systemctl enable -q gymgang-backup.timer
systemctl restart gymgang-backup.timer
echo "可以登录：${NEW_APPLE:+Apple（$NEW_APPLE）}${NEW_GOOGLE:+ Google}"
echo "安装完成"
