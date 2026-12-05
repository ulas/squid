# Squid Proxy Kurulum ve Yönetim Betiği (`ulas/squid`)

Debian (11 / 12 / 13) ve Ubuntu (20.04 / 22.04 / 24.04 / 26.04 LTS) sistemler için tek dosyalık, yüksek anonimlik (Elite Proxy) destekli **Squid Proxy** kurulum ve yönetim betiği.

## Özellikler

- **Tek Dosya Tam Yönetim:** Harici `.conf` dosyası gerektirmez; yapılandırmayı modern Squid 5/6+ sözdizimiyle otomatik oluşturur ve `squid -k parse` ile doğrular.
- **3 Farklı Erişim Modu:**
  1. **Kullanıcı + Parola (`user`):** NCSA temel kimlik doğrulama (`htpasswd`).
  2. **IP Whitelist (`ip`):** Yalnızca belirlenen IP adreslerine parolasız erişim.
  3. **Hibrit (`hybrid`):** Belirli IP'lere doğrudan, diğer istemcilere parola ile erişim.
- **Elite Anonimlik & Sıfır Disk Logu:** `forwarded_for delete` ve `via off` ayarlarıyla istemci IP bilgisini gizler; erişim/önbellek loglarını kapatarak disk yazımını önler.
- **Dahili Yönetim Menüsü:** Kullanıcı ekleme/silme, IP beyaz liste, alan adı engelleme (`blacklist.acl`), güvenlik duvarı (UFW/iptables) port açma ve temiz kaldırma seçenekleri içerir.

## Hızlı Kurulum

```bash
apt-get update && apt-get install -y curl && curl -fsSL [https://raw.githubusercontent.com/ulas/squid/main/squid.sh](https://raw.githubusercontent.com/ulas/squid/main/squid.sh) -o squid.sh && chmod +x squid.sh && ./squid.sh
```

## Tek Komutla Otomatik Kurulum ve Parametreler

```bash
# Varsayılan ayarlarla (Port 8080, Kullanıcı/Parola modu) doğrudan kurulum:
./squid.sh --auto

# Özel port ile kurulum (Örn: 3128):
./squid.sh --auto 3128

# Kurulum sonrası hızlı kullanıcı ekleme:
./squid.sh --add-user kullaniciadi parola

# Aktif servis ve port durumunu görüntüleme:
./squid.sh --status

# Squid Proxy'yi sistemden tamamen kaldırma:
./squid.sh --uninstall
```

## Manuel Kullanıcı Yönetimi

Menüdeki **3. seçenek** üzerinden veya doğrudan komut satırından yeni kullanıcı ekleyebilirsiniz:

```bash
htpasswd -b /etc/squid/passwd yeniKullanici yeniParola
systemctl reload squid
```

*(Not: `-c` parametresi mevcut `/etc/squid/passwd` dosyasını sıfırlar; mevcut kullanıcıları korumak için yalnızca `-b` kullanın.)*