#!/bin/sh
# Installs and starts vsftpd and ProFTPD on a throw-away Ubuntu machine. Needs root.
set -eu
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
# The two packages exclude each other, so a copy of vsftpd stays when ProFTPD replaces it.
apt-get install -y -qq vsftpd openssl >/dev/null
systemctl stop vsftpd 2>/dev/null || true
cp "$(command -v vsftpd)" /usr/local/bin/fiuuu-vsftpd
cp /etc/pam.d/vsftpd /etc/pam.d/fiuuu-vsftpd
apt-get install -y -qq proftpd-core proftpd-mod-crypto >/dev/null
systemctl stop proftpd 2>/dev/null || true

useradd -m -s /bin/bash fiuuu
echo 'fiuuu:fiuuu-test' | chpasswd
work=/etc/fiuuu-test
mkdir -p "$work" /var/run/vsftpd/empty /run/proftpd
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=localhost -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
chmod 600 "$work/key.pem"

cat > "$work/vsftpd.conf" <<CONF
listen=YES
listen_port=2121
anonymous_enable=NO
local_enable=YES
write_enable=YES
local_umask=022
ssl_enable=YES
force_local_logins_ssl=YES
force_local_data_ssl=YES
require_ssl_reuse=YES
rsa_cert_file=$work/cert.pem
rsa_private_key_file=$work/key.pem
pam_service_name=fiuuu-vsftpd
secure_chroot_dir=/var/run/vsftpd/empty
CONF
fiuuu-vsftpd "$work/vsftpd.conf" > /var/log/fiuuu-vsftpd.log 2>&1 &

for port in 2122 2123; do
  cat > "$work/proftpd-$port.conf" <<CONF
ServerName fiuuu
ServerType standalone
DefaultServer on
Port $port
User proftpd
Group nogroup
PidFile /run/proftpd/$port.pid
ScoreboardFile /run/proftpd/$port.score
AllowOverwrite on
AllowStoreRestart on
AllowRetrieveRestart on
CONF
done
cat >> "$work/proftpd-2122.conf" <<CONF
LoadModule mod_tls.c
TLSEngine on
TLSRequired on
TLSRSACertificateFile $work/cert.pem
TLSRSACertificateKeyFile $work/key.pem
TLSLog /var/log/fiuuu-proftpd-tls.log
CONF
proftpd -c "$work/proftpd-2122.conf"
proftpd -c "$work/proftpd-2123.conf"
sleep 1
ss -ltn | grep -E ':212[123]'
