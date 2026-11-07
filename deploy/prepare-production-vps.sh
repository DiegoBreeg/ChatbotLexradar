#!/usr/bin/env bash
# Prepare only the explicitly named fresh target; never touches the source VPS.
set -euo pipefail
umask 077
expected_hostname="${1:?Pass the hostname of the new VPS}"
[[ "$EUID" == 0 && "$expected_hostname" =~ ^[a-zA-Z0-9-]+$ && "$(hostname -s)" == "$expected_hostname" ]] || { echo 'Unexpected target host.' >&2; exit 1; }
[[ ! -e /opt/lexradar-bot/app/deploy/.env ]] || { echo 'Target already contains an installation; inspect it before preparation.' >&2; exit 1; }
. /etc/os-release
[[ "$ID" == ubuntu && ( "$VERSION_ID" == 24.04 || "$VERSION_ID" == 26.04 ) && "$(dpkg --print-architecture)" == amd64 ]] || { echo 'Unsupported target platform.' >&2; exit 1; }
sshd -t
[[ -s /root/.ssh/authorized_keys ]] || { echo 'Install the SSH public key first.' >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl ufw fail2ban unattended-upgrades openssl rsync
install -d -m 755 /etc/apt/keyrings
curl --fail --silent --show-error --location https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod 644 /etc/apt/keyrings/docker.asc
cat > /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${UBUNTU_CODENAME:-$VERSION_CODENAME}
Components: stable
Architectures: amd64
Signed-By: /etc/apt/keyrings/docker.asc
EOF
chmod 644 /etc/apt/sources.list.d/docker.sources
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker fail2ban unattended-upgrades
timedatectl set-timezone America/Sao_Paulo

# Keep the owner's root password and existing SSH configuration unchanged.
# The caller must already have verified a second independent SSH key session.
mapfile -t ssh_ports < <(sshd -T | awk '$1 == "port" {print $2}')
[[ "${#ssh_ports[@]}" -ge 1 ]]
ufw default deny incoming
ufw default allow outgoing
for port in "${ssh_ports[@]}"; do [[ "$port" =~ ^[0-9]+$ ]] && ufw limit "$port/tcp"; done
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable
install -d -m 700 /opt/lexradar-bot /opt/lexradar-bot/incoming /opt/lexradar-bot/backups
docker version --format '{{.Server.Version}}'
docker compose version
echo 'Fresh production target prepared; no application, database, provider or worker has been started.'
