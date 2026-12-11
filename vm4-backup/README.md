# VM4 — Backup + Monitoring

Fungsi: server log terpusat (rsyslog), server waktu (chrony), backup pull
`pg_dump` dari VM3, enkripsi age, uji restore mingguan, dan pemeriksaan backup
basi/pola serangan.

Kredensial `ag_backup` dan `ag_backup_status` **hanya** ada di VM4.

## Urutan

```bash
sudo install -d -m 0750 /etc/travel-app
sudo cp deploy.env.example /etc/travel-app/vm4.env
sudo cp backup.env.example /etc/travel-app/backup.env
sudoeditor /etc/travel-app/vm4.env /etc/travel-app/backup.env
sudo chmod 0600 /etc/travel-app/vm4.env /etc/travel-app/backup.env

sudo ./10-base.sh
sudo ./20-rsyslog-server.sh
sudo ./25-tls-ca.sh          # butuh /root/pki/ca.crt dari 00-pki/
sudo ./30-chrony.sh
sudo ./40-ssh.sh             # buat key per tujuan, lalu pasang manual
sudo ./50-backup.sh
sudo ./60-restore-test.sh
sudo ./70-monitoring.sh
sudo ./80-firewall.sh
```

## age

Buat pasangan kunci di mesin offline (laptop):

```bash
age-keygen -o age.key
# public key: age1...
```

- Baris public key dimasukkan ke `AGE_RECIPIENT` di `backup.env`.
- Private key disalin ke VM4 sebagai `/etc/travel-app/age.key`, mode `0600`.
- Simpan salinan private key di media offline. Tanpa itu backup tidak bisa
  direstore.

## Uji manual

```bash
# Backup sekali
sudo /usr/local/sbin/travel-backup.sh
ls -l /var/backups/travel-app/
sha256sum -c /var/backups/travel-app/*.sha256

# Restore test
sudo /usr/local/sbin/travel-restore-test.sh

# Monitoring
sudo /usr/local/sbin/travel-monitoring.sh

# Lihat status tercatat
PGPASSWORD='...' psql "host=10.10.33.13 dbname=travel_agensi user=ag_backup \
  sslmode=verify-full sslrootcert=/etc/ssl/travel-app/ca.crt" \
  -c "SELECT waktu_selesai, jenis, status, nama_file, ukuran_byte
      FROM app.backup_log ORDER BY backup_id DESC LIMIT 10;"
```

## Catatan

- `pg_dump` berjalan sebagai `ag_backup` (SELECT seluruh tabel). Ini kebutuhan
  dump, bukan operasi webapp. Jangan menaruh password role ini di VM2.
- Status ditulis lewat `app.fn_catat_backup` sebagai `ag_backup_status`; role
  itu tidak bisa INSERT/UPDATE/DELETE tabel secara langsung.
- `travel-backup.service` memakai lock `/run/lock/travel-backup.lock`;
  `travel-restore-test.service` memakai shared lock supaya tidak membaca file
  saat backup sedang menulis.
- Timer tidak diaktifkan otomatis jika `backup.env` masih berisi `__GANTI__`.
