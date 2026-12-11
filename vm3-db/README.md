# VM3 — Database

Fungsi: PostgreSQL 18 dengan TLS, role terpisah, `pg_hba.conf` ketat, dan
`pgaudit`. Hanya menerima koneksi dari VM2 (aplikasi) dan VM4 (backup).

## Urutan

```bash
sudo install -d -m 0750 /etc/travel-app
sudo cp deploy.env.example /etc/travel-app/vm3.env
sudo cp db.env.example /etc/travel-app/db.env
sudoeditor /etc/travel-app/vm3.env /etc/travel-app/db.env
sudo chmod 0600 /etc/travel-app/vm3.env /etc/travel-app/db.env

# Sertifikat: buat vm3.key + vm3.crt di laptop/Windows dengan
# deploy-vm/00-pki/windows/New-TravelCert.ps1, lalu salin vm3.crt, vm3.key,
# dan ca.crt ke /root/pki/. Tidak ada key yang dibuat di VM ini.
# Salin repo ke /root/travel-app (SOURCE_DIR) lebih dulu.
sudo ./10-base.sh
sudo ./20-tls.sh
sudo ./30-postgresql.sh
sudo ./40-schema.sh
sudo ./50-pg-hba.sh
sudo ./60-firewall.sh
sudo ./70-pgaudit.sh
```

## Password

`db.env` berisi password semua role, termasuk `ag_backup` dan
`ag_backup_status`. File ini **hanya** ada di VM3 (dan nilai backup disalin ke
VM4 lewat mekanisme terpisah). Jangan menaruh `ag_backup` di config webapp.

## Verifikasi

```bash
# TLS aktif
sudo -u postgres psql -Atc 'SHOW ssl;'

# pg_hba valid
sudo -u postgres psql -c \
  "SELECT line_number, type, database, user_name, address, auth_method, error \
   FROM pg_hba_file_rules;"

# Role tidak bisa membaca password_hash
PGPASSWORD='...' psql "host=10.10.22.13 dbname=travel_agensi user=ag_super \
  sslmode=verify-full sslrootcert=/etc/ssl/travel-app/ca.crt" \
  -c 'SELECT password_hash FROM app.akun_pengguna LIMIT 1;'
# harus ERROR: permission denied

# Backup object ada
sudo -u postgres psql -d travel_agensi -Atc \
  "SELECT to_regclass('app.backup_log'), to_regclass('app.v_backup_log');"
```

## Catatan urutan

`08_backup.sql` selalu dijalankan **setelah** `99_verify.sql` karena
`99_verify.sql` menghitung 17 view dan 19 function persis seperti baseline.
`08_backup.sql` idempoten (CREATE IF NOT EXISTS / CREATE OR REPLACE) dan punya
asersi sendiri untuk objek backup. Jika nanti `99_verify.sql` diperluas, urutan
ini bisa diubah.
