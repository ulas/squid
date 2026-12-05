#!/bin/bash
# ==============================================================================
# SQUID.SH: Hepsi Bir Arada Modern Squid Proxy Kurulum ve Yonetim Betigi
# Repo: https://github.com/ulas/squid
# Uyumluluk: Debian 11/12/13 & Ubuntu 20.04/22.04/24.04/26.04 LTS
# ==============================================================================

# Windows CRLF satir sonlarini otomatik temizle
if grep -q $'\r' "$0" 2>/dev/null; then
  sed -i 's/\r$//' "$0"
  exec bash "$0" "$@"
fi

set -e

PROXY_PORT="8080"
AUTH_MODE="user"        # user | ip | hybrid
WHITELIST_IPS=""
ANON_MODE="yes"         # yes | no
BACKUP_DIR="/root/squid-yedek-$(date +%Y%m%d_%H%M%S)"

if [ "$(id -u)" -ne 0 ]; then
  echo "[HATA] Lutfen root yetkisiyle calistirin: sudo bash $0"
  exit 1
fi

check_os() {
  if [ -f /etc/os-release ]; then
    . /etc/os-release
    if [ "${ID:-}" != "ubuntu" ] && [ "${ID:-}" != "debian" ]; then
      echo "[UYARI] Bu betik Debian/Ubuntu icin tasarlanmistir (Algilanan: ${ID:-bilinmiyor})."
    fi
  fi
}

find_auth_helper() {
  for p in \
    /usr/lib/squid/basic_ncsa_auth \
    /usr/lib/squid3/basic_ncsa_auth \
    /usr/libexec/squid/basic_ncsa_auth; do
    if [ -x "$p" ]; then
      echo "$p"
      return 0
    fi
  done
  echo "/usr/lib/squid/basic_ncsa_auth"
}

open_firewall_port() {
  local port="$1"
  if command -v ufw >/dev/null 2>&1; then
    ufw allow "${port}/tcp" >/dev/null 2>&1 || true
    systemctl is-active --quiet ufw && ufw reload >/dev/null 2>&1 || true
  fi
  if command -v iptables >/dev/null 2>&1; then
    iptables -C INPUT -p tcp --dport "${port}" -j ACCEPT 2>/dev/null || \
      iptables -I INPUT -p tcp --dport "${port}" -j ACCEPT 2>/dev/null || true
    if command -v netfilter-persistent >/dev/null 2>&1; then
      netfilter-persistent save >/dev/null 2>&1 || true
    fi
  fi
}

write_squid_conf() {
  local auth_bin
  auth_bin=$(find_auth_helper)

  mkdir -p /etc/squid
  touch /etc/squid/passwd
  touch /etc/squid/blacklist.acl
  touch /etc/squid/whitelist_ips.acl
  chown proxy:proxy /etc/squid/passwd /etc/squid/blacklist.acl /etc/squid/whitelist_ips.acl 2>/dev/null || true
  chmod 640 /etc/squid/passwd

  if [ -n "$WHITELIST_IPS" ]; then
    printf "" > /etc/squid/whitelist_ips.acl
    for ip in $WHITELIST_IPS; do
      echo "$ip" >> /etc/squid/whitelist_ips.acl
    done
  fi

  cat <<EOF > /etc/squid/squid.conf
# Modern Squid Proxy Yapilandirmasi - $(date '+%Y-%m-%d %H:%M')
http_port ${PROXY_PORT}
cache deny all
hierarchy_stoplist cgi-bin ?

# Loglama ve Performans (Disk yazimini minimize eder)
access_log none
cache_store_log none
cache_log /dev/null
logfile_rotate 0

refresh_pattern ^ftp: 1440 20% 10080
refresh_pattern ^gopher: 1440 0% 1440
refresh_pattern -i (/cgi-bin/|\\?) 0 0% 0
refresh_pattern . 0 20% 4320

# Port ve Baglanti ACL Tanimlari
acl SSL_ports port 1-65535
acl Safe_ports port 1-65535
acl CONNECT method CONNECT
acl siteblacklist dstdomain "/etc/squid/blacklist.acl"
acl allowed_ips src "/etc/squid/whitelist_ips.acl"

http_access allow manager localhost
http_access deny manager
http_access deny !Safe_ports
http_access deny CONNECT !SSL_ports
http_access deny siteblacklist

# NCSA Kullanici Dogrulama Parametreleri
auth_param basic program ${auth_bin} /etc/squid/passwd
auth_param basic children 5 startup=1 idle=1
auth_param basic realm Squid Proxy Server
auth_param basic credentialsttl 2 hours
acl password proxy_auth REQUIRED

# Erisim Politikasi (Mod: ${AUTH_MODE})
http_access allow localhost
EOF

  case "$AUTH_MODE" in
    user)
      echo "http_access allow password" >> /etc/squid/squid.conf
      ;;
    ip)
      echo "http_access allow allowed_ips" >> /etc/squid/squid.conf
      ;;
    hybrid)
      echo "http_access allow allowed_ips" >> /etc/squid/squid.conf
      echo "http_access allow password" >> /etc/squid/squid.conf
      ;;
  esac

  echo "http_access deny all" >> /etc/squid/squid.conf

  if [ "$ANON_MODE" = "yes" ]; then
    cat <<'EOF' >> /etc/squid/squid.conf

# Anonimlik ve Header Filtreleme (Elite Proxy Modu)
via off
forwarded_for delete
request_header_access Allow allow all
request_header_access Authorization allow all
request_header_access WWW-Authenticate allow all
request_header_access Proxy-Authorization allow all
request_header_access Proxy-Authenticate allow all
request_header_access Cache-Control allow all
request_header_access Content-Encoding allow all
request_header_access Content-Length allow all
request_header_access Content-Type allow all
request_header_access Date allow all
request_header_access Expires allow all
request_header_access Host allow all
request_header_access If-Modified-Since allow all
request_header_access Last-Modified allow all
request_header_access Location allow all
request_header_access Pragma allow all
request_header_access Accept allow all
request_header_access Accept-Charset allow all
request_header_access Accept-Encoding allow all
request_header_access Accept-Language allow all
request_header_access Content-Language allow all
request_header_access Mime-Version allow all
request_header_access Retry-After allow all
request_header_access Title allow all
request_header_access Connection allow all
request_header_access Proxy-Connection allow all
request_header_access User-Agent allow all
request_header_access Cookie allow all
request_header_access All deny all
EOF
  fi
}

install_squid() {
  check_os
  echo "[1/4] Mevcut ayarlar yedekleniyor: ${BACKUP_DIR}"
  mkdir -p "${BACKUP_DIR}"
  [ -f /etc/squid/squid.conf ] && cp /etc/squid/squid.conf "${BACKUP_DIR}/"
  [ -f /etc/squid/passwd ] && cp /etc/squid/passwd "${BACKUP_DIR}/"

  echo "[2/4] Squid ve gerekli araclar kuruluyor..."
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq squid apache2-utils ufw iptables-persistent iproute2

  echo "[3/4] Squid yapilandirmasi olusturuluyor (Port: ${PROXY_PORT}, Mod: ${AUTH_MODE})..."
  write_squid_conf

  if ! squid -k parse >/dev/null 2>&1; then
    echo "[HATA] Squid yapilandirmasinda sözdizimi hatasi tespit edildi!"
    squid -k parse
    exit 1
  fi

  echo "[4/4] Guvenlik duvari portlari aciliyor ve servis baslatiliyor..."
  open_firewall_port "${PROXY_PORT}"
  systemctl daemon-reload
  systemctl enable squid >/dev/null 2>&1
  systemctl restart squid

  echo ""
  echo "[OK] Squid Proxy basariyla kuruldu ve aktif edildi!"
  show_status
}

show_status() {
  echo ""
  echo "================ SQUID PROXY DURUMU ================"
  systemctl is-active --quiet squid && echo "Servis Durumu   : AKTIF" || echo "Servis Durumu   : PASIF"
  PORT_NOW=$(grep -E '^http_port ' /etc/squid/squid.conf 2>/dev/null | awk '{print $2}' | head -n 1)
  echo "Aktif Port      : ${PORT_NOW:-bilinmiyor}"
  echo "Kayitli Kullanici Sayisi : $(wc -l < /etc/squid/passwd 2>/dev/null || echo 0)"
  echo "Izinli IP Sayisi         : $(grep -cve '^\s*$' /etc/squid/whitelist_ips.acl 2>/dev/null || echo 0)"
  echo "Engelli Domain Sayisi    : $(grep -cve '^\s*$' /etc/squid/blacklist.acl 2>/dev/null || echo 0)"
  echo "--- Dinlenen Soket ---"
  ss -tlnp 2>/dev/null | grep squid || echo "Squid portu dinlenmiyor."
  echo "===================================================="
  echo ""
}

manage_users() {
  echo ""
  echo "--- KULLANICI YONETIMI ---"
  echo " 1) Yeni Kullanici Ekle / Sifre Guncelle"
  echo " 2) Kullanici Sil"
  echo " 3) Kayitli Kullanicilari Listele"
  echo " 0) Geri Don"
  read -rp "Seciminiz: " U_SEC
  case "$U_SEC" in
    1)
      read -rp "Kullanici Adi: " K_USER
      read -rsp "Parola: " K_PASS
      echo ""
      if [ -z "$K_USER" ] || [ -z "$K_PASS" ]; then
        echo "[HATA] Kullanici adi veya parola bos olamaz."
        return
      fi
      htpasswd -b /etc/squid/passwd "$K_USER" "$K_PASS"
      chown proxy:proxy /etc/squid/passwd 2>/dev/null || true
      systemctl reload squid 2>/dev/null || systemctl restart squid
      echo "[OK] '$K_USER' kullanicisi kaydedildi ve Squid guncellendi."
      ;;
    2)
      read -rp "Silinecek Kullanici Adi: " D_USER
      if [ -n "$D_USER" ]; then
        htpasswd -D /etc/squid/passwd "$D_USER" 2>/dev/null || true
        systemctl reload squid 2>/dev/null || systemctl restart squid
        echo "[OK] '$D_USER' silindi."
      fi
      ;;
    3)
      echo "--- Kayitli Kullanicilar ---"
      cut -d':' -f1 /etc/squid/passwd 2>/dev/null || echo "Kullanici yok."
      ;;
  esac
}

manage_ips() {
  echo ""
  echo "--- IP WHITELIST YONETIMI ---"
  echo " 1) Izinli IP Ekle (Ornek: 1.2.3.4 veya 1.2.3.0/24)"
  echo " 2) Izinli IP Sil"
  echo " 3) Izinli IP Listesini Gor"
  echo " 0) Geri Don"
  read -rp "Seciminiz: " I_SEC
  case "$I_SEC" in
    1)
      read -rp "Eklenecek IP Adresi: " ADD_IP
      if [ -n "$ADD_IP" ]; then
        grep -qxF "$ADD_IP" /etc/squid/whitelist_ips.acl 2>/dev/null || echo "$ADD_IP" >> /etc/squid/whitelist_ips.acl
        systemctl reload squid 2>/dev/null || systemctl restart squid
        echo "[OK] $ADD_IP izinli listeye eklendi."
      fi
      ;;
    2)
      read -rp "Silinecek IP Adresi: " DEL_IP
      if [ -n "$DEL_IP" ]; then
        sed -i "\|^${DEL_IP}$|d" /etc/squid/whitelist_ips.acl
        systemctl reload squid 2>/dev/null || systemctl restart squid
        echo "[OK] $DEL_IP silindi."
      fi
      ;;
    3)
      cat /etc/squid/whitelist_ips.acl 2>/dev/null || echo "Kayitli IP yok."
      ;;
  esac
}

manage_blacklist() {
  echo ""
  echo "--- DOMAIN ENGELLEME (BLACKLIST) ---"
  echo " 1) Engellenecek Domain Ekle (Ornek: .ornek.com)"
  echo " 2) Engelli Domain Kaldir"
  echo " 3) Engelli Domainleri Listele"
  echo " 0) Geri Don"
  read -rp "Seciminiz: " B_SEC
  case "$B_SEC" in
    1)
      read -rp "Domain adi (.site.com formatinda): " ADD_DOM
      if [ -n "$ADD_DOM" ]; then
        grep -qxF "$ADD_DOM" /etc/squid/blacklist.acl 2>/dev/null || echo "$ADD_DOM" >> /etc/squid/blacklist.acl
        systemctl reload squid 2>/dev/null || systemctl restart squid
        echo "[OK] $ADD_DOM engellendi."
      fi
      ;;
    2)
      read -rp "Kaldirilacak Domain: " DEL_DOM
      if [ -n "$DEL_DOM" ]; then
        sed -i "\|^${DEL_DOM}$|d" /etc/squid/blacklist.acl
        systemctl reload squid 2>/dev/null || systemctl restart squid
        echo "[OK] $DEL_DOM engeli kaldirildi."
      fi
      ;;
    3)
      cat /etc/squid/blacklist.acl 2>/dev/null || echo "Engelli domain yok."
      ;;
  esac
}

uninstall_squid() {
  echo "[UYARI] Squid Proxy sistemden kaldiriliyor..."
  systemctl stop squid 2>/dev/null || true
  systemctl disable squid 2>/dev/null || true
  apt-get remove -y --purge squid squid-common 2>/dev/null || true
  rm -rf /etc/squid /var/spool/squid /var/log/squid
  echo "[OK] Squid Proxy tamamen kaldirildi."
}

# ==============================================================================
# KOMUT SATIRI PARAMETRELERI
# ==============================================================================
case "${1:-}" in
  --auto)
    PROXY_PORT="${2:-8080}"
    AUTH_MODE="user"
    install_squid
    exit 0
    ;;
  --ip-mode)
    PROXY_PORT="8080"
    AUTH_MODE="ip"
    WHITELIST_IPS="${2:-}"
    install_squid
    exit 0
    ;;
  --add-user)
    if [ -n "${2:-}" ] && [ -n "${3:-}" ]; then
      htpasswd -b /etc/squid/passwd "$2" "$3"
      systemctl reload squid 2>/dev/null || systemctl restart squid
      echo "[OK] Kullanici eklendi: $2"
    else
      echo "Kullanim: $0 --add-user <kullanici> <parola>"
      exit 1
    fi
    exit 0
    ;;
  --status)
    show_status
    exit 0
    ;;
  --uninstall)
    uninstall_squid
    exit 0
    ;;
esac

# ==============================================================================
# ETKILESIMLI YONETIM MENUSU
# ==============================================================================
while true; do
  echo "===================================================="
  echo "      SQUID PROXY HEPSI BIR ARADA YONETIM MENUSU"
  echo "===================================================="
  echo " 1) Hizli Kurulum (Port: 8080 - Kullanici/Parola Modu)"
  echo " 2) Ozel Kurulum (Port, IP Whitelist veya Hibrit Mod)"
  echo " 3) Proxy Kullanici Ekle / Sil / Listele"
  echo " 4) IP Whitelist Yonetimi (IP Ekle / Sil)"
  echo " 5) Site Engelleme (Blacklist Domain Ekle / Sil)"
  echo " 6) Aktif Servis ve Port Durumunu Gor"
  echo " 7) Squid Servisini Yeniden Baslat"
  echo " 8) Squid Proxy'yi Sistemden Kaldir"
  echo " 0) Cikis"
  echo "===================================================="
  read -rp "Seciminiz: " SECIM

  case "$SECIM" in
    1)
      PROXY_PORT="8080"
      AUTH_MODE="user"
      ANON_MODE="yes"
      install_squid
      ;;
    2)
      read -rp "Proxy Portu [8080]: " IN_PORT
      PROXY_PORT="${IN_PORT:-8080}"
      echo "Erisim Modu Secin:"
      echo "  1) Sadece Kullanici Adi + Parola (Varsayilan)"
      echo "  2) Sadece IP Whitelist (Parolasiz, belirli IP'lere acik)"
      echo "  3) Hibrit (Izinli IP'ler parolasiz + Digerleri parolali)"
      read -rp "Mod [1]: " IN_MOD
      case "${IN_MOD:-1}" in
        2)
          AUTH_MODE="ip"
          read -rp "Izin verilecek IP adresleri (boslukla ayirin): " WHITELIST_IPS
          ;;
        3)
          AUTH_MODE="hybrid"
          read -rp "Parolasiz izin verilecek IP adresleri (boslukla ayirin): " WHITELIST_IPS
          ;;
        *)
          AUTH_MODE="user"
          ;;
      esac
      read -rp "Elite Anonimlik (IP ve Proxy Header gizleme) aktif olsun mu? (e/h) [e]: " IN_ANON
      [ "$IN_ANON" = "h" ] && ANON_MODE="no" || ANON_MODE="yes"
      install_squid
      ;;
    3) manage_users ;;
    4) manage_ips ;;
    5) manage_blacklist ;;
    6) show_status ;;
    7)
      squid -k parse && systemctl restart squid && echo "[OK] Squid yeniden baslatildi."
      ;;
    8)
      read -rp "Squid kaldirilacak. Onaylamak icin EVET yazin: " ONAY
      [ "$ONAY" = "EVET" ] && uninstall_squid
      ;;
    0) exit 0 ;;
    *) echo "[UYARI] Gecersiz secim." ;;
  esac
done