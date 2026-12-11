# Rencana Deploy — Runbook Eksekusi

Dokumen ini adalah urutan eksekusi yang dipakai saat membangun lab. Rancangan
arsitektur tetap di `arch-plan.md`; peta VM dan lokasi file rahasia ada di
`README.md`; perintah rinci ada di komentar setiap skrip.

Aturan umum:

- Satu fase selesai dan diverifikasi sebelum fase berikutnya.
- Snapshot VM sebelum setiap fase yang mengubah firewall/TLS.
- Jangan menyalin `ca.key`, `backup.env`, atau `db.env` ke VM yang tidak
  membutuhkannya.
- Jika skrip gagal, buka file skrip dan ketik blok `Manual:` yang setara. Jangan
  menambal dengan perintah yang tidak tercatat.

## Fase 0 — Persiapan offline (Windows)

Seluruh PKI dikerjakan di laptop/PC Windows dengan PowerShell + `openssl.exe`,
terpisah dari VM. VM tidak pernah membuat key atau menjalankan langkah PKI.
Jalankan dari `deploy-vm\00-pki\windows`.

| Langkah | Perintah | Bukti selesai |
|---|---|---|
| 0.1 Buat CA | `powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCA.ps1` | `ca.crt` ada, fingerprint dicatat |
| 0.2 Buat sertifikat VM1 | `powershell ... -File .\New-TravelCert.ps1 vm1` | `vm1.key`, `vm1.csr`, `vm1.crt` ada |
| 0.3 Buat sertifikat VM3 | `powershell ... -File .\New-TravelCert.ps1 vm3` | `vm3.key`, `vm3.csr`, `vm3.crt` ada |
| 0.4 Verifikasi | `openssl verify -CAfile ca.crt vm1.crt` dan `... vm3.crt` | `OK` |
| 0.5 Siapkan kunci age | `age-keygen -o age.key` di laptop | public key dicatat, private key disimpan offline |
| 0.6 Simpan salinan | `ca.key`, `vm1.key`, `vm3.key`, `age.key` | media offline/terenkripsi, bukan di VM/repo |

Gate: `ca.crt` bisa diverifikasi, SAN VM1 memuat IP eksternal `10.10.1.11`, SAN
VM3 memuat `10.10.22.13` dan `10.10.33.13`, dan public key setiap `.crt` cocok
dengan `.key` di folder PKI Windows. Lab ini tidak memakai DNS; lawan mengakses
`https://10.10.1.11` dari `10.30.3.0/24`, dan MikroTik me-route kedua subnet.

## Fase 1 — Infrastruktur VMware

1. Buat empat VM Debian 13 di LAN Segment sesuai `arch-plan.md`.
2. Pasang alamat:
   - VM1 `10.10.1.11/24` (eksternal/MikroTik), `10.10.11.11/24`, `10.10.33.11/24`.
   - VM2 `10.10.11.12/24`, `10.10.22.12/24`, `10.10.33.12/24`.
   - VM3 `10.10.22.13/24`, `10.10.33.13/24`.
   - VM4 `10.10.33.14/24`.
3. Pastikan route antar segmen hanya lewat interface yang benar; tidak ada
   gateway default ke internet di VM3.
4. Snapshot semua VM (baseline kosong).
5. Catat nama interface tiap VM (`ip -br addr`) untuk file `vmN.env`.

Gate: VM4 bisa `ping` alamat manajemen VM1–VM3; VM1 tidak bisa `ping` VM3;
VM2 tidak bisa `ping` VM1 lewat SEG-DB. Internet masih boleh aktif selama paket
belum terpasang; `ufw` di fase masing-masing yang akan memutus egress.

## Fase 2 — CA dan secret di VM

Semua file di tabel berasal dari folder PKI di laptop/Windows
(`C:\Users\<nama>\travel-pki`). Tidak ada key yang dibuat di VM. Salin dengan
jalur aman (scp dari Windows/VM4, bukan chat):

| VM | File wajib sebelum skrip |
|---|---|
| VM1 | `/root/pki/ca.crt`, `vm1.crt`, `vm1.key`; `/etc/travel-app/vm1.env` |
| VM2 | `/root/pki/ca.crt`; `/etc/travel-app/vm2.env`, `db-roles.env` |
| VM3 | `/root/pki/ca.crt`, `vm3.crt`, `vm3.key`; `/etc/travel-app/vm3.env`, `db.env` |
| VM4 | `/root/pki/ca.crt`; `/etc/travel-app/vm4.env`, `backup.env`, `age.key` |

Isi password role yang sama di VM2 (`db-roles.env`) dan VM3 (`db.env`) untuk
`AUTH_PW` … `SUPER_PW`. `BACKUP_PW` dan `BACKUP_STATUS_PW` hanya di VM3 dan VM4.

Gate: semua file `chmod 0600` (kecuali `*.crt` 0644), tidak ada placeholder
`__GANTI__` pada file yang akan dipakai.

## Fase 3 — VM4 dasar (log + waktu)

Tujuan: VM lain punya tujuan log dan sumber waktu sebelum dikonfigurasi.

```bash
cd deploy-vm/vm4-backup
sudo ./10-base.sh
sudo ./20-rsyslog-server.sh
sudo ./30-chrony.sh
```

Gate:

```bash
ss -lntp | grep ':514 '
chronyc tracking
```

## Fase 4 — VM3 database

```bash
cd deploy-vm/vm3-db
sudo ./10-base.sh
sudo ./20-tls.sh
sudo ./30-postgresql.sh
sudo ./40-schema.sh
sudo ./50-pg-hba.sh
sudo ./60-firewall.sh
sudo ./70-pgaudit.sh
```

Gate:

```bash
sudo -u postgres psql -Atc 'SHOW ssl;'                 # on
sudo -u postgres psql -Atc 'SHOW password_encryption;' # scram-sha-256
sudo -u postgres psql -c "SELECT * FROM pg_hba_file_rules WHERE error IS NOT NULL;"
```

`40-schema.sh` menjalankan `99_verify.sql` sebelum `08_backup.sql`. Jangan
mengubah urutan itu tanpa menyesuaikan hitungan view di `99_verify.sql`.

## Fase 5 — VM2 aplikasi

```bash
cd deploy-vm/vm2-app
sudo ./10-base.sh
sudo ./20-php-fpm.sh
sudo ./25-tls-ca.sh
sudo ./30-app.sh
sudo ./40-config.sh
sudo ./50-nginx.sh
sudo ./60-firewall.sh
sudo ./70-aide.sh
```

Gate:

```bash
curl -sSI http://127.0.0.1/login            # 200/303 dari VM2
sudo -u www-data php -r '...'               # koneksi DB dengan TLS: on
```

Belum ada trafik dari VM1 sampai Fase 6. Jangan menyalakan `60-firewall.sh`
sebelum key SSH VM4 terpasang; jika terkunci, masuk konsol VMware dan
`ufw disable`.

## Fase 6 — VM1 reverse proxy

```bash
cd deploy-vm/vm1-proxy
sudo ./10-base.sh
sudo ./20-tls.sh
sudo ./30-nginx.sh
sudo ./40-firewall.sh
sudo ./50-fail2ban.sh
```

Gate:

```bash
curl -sSI http://10.10.1.11/ | head              # 301 ke HTTPS
curl -sSI --cacert ca.crt https://10.10.1.11/login
sudo nginx -t
sudo fail2ban-client status
```

Lab ini tidak memakai DNS. `SERVER_NAME` di `vm1.env` dan `BASE_URL` di
`vm2.env` sama-sama memakai `10.10.1.11`; jangan mencampur hostname dan IP
karena cookie `__Host-` dan pemeriksaan origin CSRF akan gagal. Jalankan gate
dari host yang bisa me-route ke `10.10.1.0/24`.

## Fase 7 — VM4 backup, restore test, monitoring, firewall

```bash
cd deploy-vm/vm4-backup
sudo ./25-tls-ca.sh
sudo ./40-ssh.sh
# pasang public key VM4 ke VM1-3 secara manual, verifikasi fingerprint
sudo ./50-backup.sh
sudo ./60-restore-test.sh
sudo ./70-monitoring.sh
sudo ./80-firewall.sh
```

Gate:

```bash
sudo /usr/local/sbin/travel-backup.sh          # SUKSES
sudo /usr/local/sbin/travel-restore-test.sh    # SUKSES
sudo /usr/local/sbin/travel-monitoring.sh      # OK
systemctl list-timers 'travel-*'
```

`80-firewall.sh` paling akhir supaya SSH setup tidak terputus.

## Fase 8 — Uji terima sebelum pentest

1. **Jalur aplikasi**: login, buka tiap role, pastikan 403 untuk halaman yang
   bukan haknya, POST tanpa CSRF 403, tanpa login 303 ke `/login`.
2. **Jalur jaringan**: dari host di SEG-APP selain VM1, `curl` ke VM2 harus
   timeout; dari host di SEG-DB selain VM2, port 5432 harus timeout; VM3 tidak
   bisa keluar internet setelah `60-firewall.sh`.
3. **TLS**: `openssl s_client` memakai `ca.crt`; database hanya `hostssl`;
   `sslmode=verify-full` berhasil dari VM2.
4. **Log terpusat**: `/var/log/remote/` berisi file per host; baris login dan
   error nginx muncul di VM4.
5. **Backup**: file `.dump.age` ada, checksum cocok, `app.backup_log` mencatat
   SUKSES, restore test lokal berhasil.
6. **Snapshot**: ambil snapshot baru setelah semua gate lolos.

## Matriks rahasia

| Rahasia | VM1 | VM2 | VM3 | VM4 | Laptop |
|---|---|---|---|---|---|
| `ca.key` | tidak | tidak | tidak | tidak | ya |
| `ca.crt` | ya | ya | ya | ya | ya |
| `vm1.key` | ya | tidak | tidak | tidak | ya (salinan lokal) |
| `vm3.key` | tidak | tidak | ya | tidak | ya (salinan lokal) |
| `db-roles.env` (role app + APP_SECRET) | tidak | ya | tidak | tidak | salinan aman |
| `db.env` (semua role DB) | tidak | tidak | ya | tidak | salinan aman |
| `backup.env` (`ag_backup`) | tidak | tidak | tidak | ya | salinan aman |
| `age.key` private | tidak | tidak | tidak | ya | ya |
| `age` public key | tidak | tidak | tidak | ya | ya |

## Reset satu VM

Jika VM harus dibangun ulang:

1. Kembalikan snapshot baseline atau instal ulang Debian.
2. Salin ulang file `/root/pki` dan `/etc/travel-app` dari salinan aman di
   laptop/Windows (`C:\Users\<nama>\travel-pki`).
3. Jalankan ulang skrip VM itu dari awal.
4. Jangan membuat CA baru kecuali seluruh lab memang dirotasi.
5. Jika VM3 dibangun ulang, pulihkan database dari backup VM4 sebelum
   menjalankan `40-schema.sh`. Jika tidak, `40-schema.sh` akan membuat database
   kosong dan seed baru.

## Yang tetap manual

- Membuat CA dan menandatangani sertifikat server di laptop/Windows (offline).
- Menyalin `ca.crt`, `vmN.crt`, dan `vmN.key` ke VM tujuan lewat jalur aman.
- Menyalin public key SSH VM4 ke `authorized_keys` VM1–VM3 setelah fingerprint
  diverifikasi.
- Menyiapkan MikroTik, LAN Segment VMware, snapshot, dan firewall host laptop.
- Me-route `10.30.3.0/24` (lawan) ke `10.10.1.0/24` (VM dan tim) di MikroTik,
  dengan VM1 statis di `10.10.1.11`. VM1 juga butuh return route/default
  gateway ke MikroTik untuk membalas `10.30.3.0/24`.
- Menjaga SEG-APP `10.10.11.0/24`, SEG-DB `10.10.22.0/24`, dan SEG-MGMT
  `10.10.33.0/24` tetap internal; jangan me-route segmen itu ke lawan.
- Menyalin file rahasia antar-VM lewat jalur aman.
