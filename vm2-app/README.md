# VM2 — Web/App

Fungsi: menjalankan PHP-FPM + nginx internal, kode aplikasi, dan koneksi TLS ke
PostgreSQL di VM3. Hanya menerima HTTP dari VM1 di SEG-APP.

## Urutan

```bash
sudo install -d -m 0750 /etc/travel-app
sudo cp deploy.env.example /etc/travel-app/vm2.env
sudo cp db-roles.env.example /etc/travel-app/db-roles.env
sudoeditor /etc/travel-app/vm2.env /etc/travel-app/db-roles.env
sudo chmod 0600 /etc/travel-app/vm2.env /etc/travel-app/db-roles.env

# Salin repo ke /root/travel-app (sesuai APP_SOURCE) lebih dulu.
sudo ./10-base.sh
sudo ./20-php-fpm.sh
sudo ./25-tls-ca.sh          # butuh /root/pki/ca.crt dari 00-pki/
sudo ./30-app.sh
sudo ./40-config.sh
sudo ./50-nginx.sh
sudo ./60-firewall.sh
sudo ./70-aide.sh
```

## Nilai rahasia

`/etc/travel-app/db-roles.env` berisi password `ag_auth` … `ag_super` dan
`APP_SECRET`. Nilai yang sama dipakai di VM3 saat `00_roles.sql` dijalankan.
Jangan menaruh password `ag_backup` di VM2.

## Verifikasi

```bash
# Dari VM2 sendiri
curl -sSI http://127.0.0.1/login

# Dari VM1 (harus 200/303, bukan 403)
curl -sS -o /dev/null -w '%{http_code}\n' http://10.10.11.12/login

# Dari host lain di SEG-APP selain VM1 (harus timeout)
curl --max-time 3 http://10.10.11.12/login

# Koneksi DB memakai TLS
sudo -u www-data php -r '
  require "/var/www/travel-app/app/bootstrap.php";
  $pdo = \app\db\connect("auth");
  var_dump($pdo->query("SHOW ssl")->fetchColumn());
'
```

## Yang perlu diperhatikan

- `BASE_URL` di `vm2.env` harus sama dengan `SERVER_NAME` di `vm1.env`. Lab ini
  memakai `https://10.10.1.11` tanpa DNS; kalau nilainya beda, POST/login
  ditolak oleh pemeriksaan origin CSRF dan cookie `__Host-` tidak ikut terbawa.
- `open_basedir` di pool hanya mengizinkan app root, `var`, dan
  `/etc/ssl/travel-app`. Jika nanti menambah direktori (mis. upload), tambahkan
  secara sadar.
- `config/config.php` adalah `root:www-data 0640`. Jangan diubah menjadi 0644.
- `rsync --delete` di `30-app.sh` tidak menghapus `config/config.php` karena
  file itu di-exclude.
- Jangan menyalin `database/`, `deploy-vm/`, atau dokumen plan ke webroot.
