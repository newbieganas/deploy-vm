# VM1 — Reverse Proxy

Fungsi: satu-satunya VM yang terlihat dari jaringan pentest. Menerima HTTPS 443,
mengalihkan HTTP 80 ke HTTPS, membatasi request, lalu meneruskan HTTP 80 ke VM2
di SEG-APP.

## Urutan

```bash
sudo install -d -m 0750 /etc/travel-app
sudo cp deploy.env.example /etc/travel-app/vm1.env
sudoeditor /etc/travel-app/vm1.env          # sesuaikan nama interface + IP
sudo chmod 0600 /etc/travel-app/vm1.env

sudo ./10-base.sh
sudo ./20-tls.sh
sudo ./30-nginx.sh
sudo ./40-firewall.sh
sudo ./50-fail2ban.sh
```

## Yang harus sudah ada sebelum mulai

- Sertifikat `vm1.crt`, private key `vm1.key`, dan `ca.crt` sudah disalin ke
  `/root/pki/`. Private key CA **tidak boleh** ada di VM ini. Prosedurnya ada
  di `deploy-vm/00-pki/README.md`: buat key + sertifikat di laptop/Windows,
  lalu salin `vm1.crt`, `vm1.key`, dan `ca.crt` ke VM ini.
- VM2 sudah terpasang nginx dan mendengar port 80 di SEG-APP.
- Nama interface benar. Cek dengan `ip -br addr`.

## Verifikasi

```bash
# HTTP harus 301 ke HTTPS
curl -sSI http://10.10.1.11/ | head

# Sertifikat dan header (tanpa DNS, pakai IP eksternal VM1)
curl -sSI --cacert /etc/ssl/travel-app/ca.crt https://10.10.1.11/login

# Rate limit login (harus muncul 429 setelah burst)
for i in $(seq 1 15); do
  curl -s -o /dev/null -w '%{http_code}\n' \
    --cacert /etc/ssl/travel-app/ca.crt https://10.10.1.11/login
done

# Firewall
sudo ufw status verbose
```

## Manual tanpa skrip

Setiap skrip menulis komentar berisi perintah manual yang sama. Ringkasnya:

1. `10-base.sh`: apt install + sysctl + chrony/rsyslog.
2. `20-tls.sh`: `install` sertifikat ke `/etc/ssl/travel-app`.
3. `30-nginx.sh`: tiga file nginx + `nginx -t` + reload.
4. `40-firewall.sh`: `ufw default deny` + allow matrix.
5. `50-fail2ban.sh`: `/etc/fail2ban/jail.local` + restart.

## Jangan lupa

- Blokir port 80/443 di interface selain `EXTERNAL_IFACE` (skrip sudah membatasi
  dengan `allow in on`).
- Jangan menaruh `ca.key`, dump, atau config aplikasi di VM1.
