# 00-pki — CA offline dan sertifikat server (Windows)

Folder ini berisi prosedur PKI yang dipakai sebelum VM1–VM4 di-deploy.
Seluruh pembuatan CA, private key server, CSR, dan penandatanganan dilakukan di
**laptop/PC Windows** yang terpisah dari VM. VM hanya menerima hasil akhir:

```text
ca.crt
<vm>.crt
<vm>.key
```

Tidak ada langkah PKI yang dijalankan di VM. Ini memenuhi aturan
`arch-plan.md`: private key CA tidak boleh ada di VM mana pun.

> Catatan pendekatan: private key server sekarang dibuat di Windows, bukan di
> VM tujuan. Konsekuensinya laptop menyimpan salinan key server. Simpan folder
> PKI di disk lokal terenkripsi (BitLocker/EFS), jangan di folder yang
> tersinkron OneDrive/Dropbox, dan jangan pernah commit ke repo.

## Prasyarat Windows

- Windows 10/11 dengan PowerShell 5.1 atau lebih baru.
- `openssl.exe`. Paling mudah: **Git for Windows** (sudah menyertakan OpenSSL)
  atau **OpenSSL 3.x**. Skrip mencari otomatis di `PATH`,
  `C:\Program Files\Git\usr\bin`, dan folder OpenSSL umum.
- Jalankan dari PowerShell biasa, **bukan PowerShell ISE** (prompt passphrase
  butuh terminal interaktif).

Jika Execution Policy memblokir skrip, pakai `-ExecutionPolicy Bypass` per
pemanggilan seperti contoh di bawah. Tidak perlu mengubah policy permanen.

## Alur

```text
Windows (PowerShell)                         VM tujuan
--------------------                         ---------
New-TravelCA.ps1    -> ca.key, ca.crt
New-TravelCert.ps1  -> vm1.key, vm1.crt
                    -> vm3.key, vm3.crt
                                             salin ca.crt + vmN.crt + vmN.key
                                             jalankan skrip TLS VM
```

Hasil default ada di:

```text
C:\Users\<nama>\travel-pki\
```

Gunakan `-PkiDir D:\travel-pki` jika ingin lokasi lain.

## 1. Buat CA (sekali)

```powershell
cd deploy-vm\00-pki\windows
powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCA.ps1
```

Skrip meminta passphrase untuk `ca.key` satu kali. Hasil:

| File | Isi | Tempat |
|---|---|---|
| `ca.key` | private key CA 4096-bit, berpassphrase | hanya laptop/Windows |
| `ca.crt` | sertifikat CA | disalin ke VM1–VM4 |
| `ca.srl` | serial number | dibuat saat sertifikat pertama ditandatangani, tetap di laptop |

Catat fingerprint SHA-256 yang dicetak. Simpan `ca.key` di media terenkripsi
dan buat salinan offline. Tanpa `ca.key`, sertifikat baru tidak bisa
diterbitkan.

## 2. Buat sertifikat server

### VM1 (reverse proxy)

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCert.ps1 vm1
```

Preset `vm1` memakai:

```text
CN  = 10.10.1.11
SAN = IP:10.10.1.11
```

Deployment ini **tidak memakai DNS**: nginx dan aplikasi diakses lewat
`https://10.10.1.11`, yaitu IP eksternal VM1 di jaringan MikroTik
(`10.10.1.0/24`). Lawan berada di `10.30.3.0/24` dan di-route oleh MikroTik.
Kalau memakai hostname, setiap klien butuh entri `hosts` atau DNS dan
`BASE_URL` harus memakai hostname yang sama.

### VM3 (database)

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCert.ps1 vm3
```

Preset `vm3` memakai:

```text
CN  = 10.10.22.13
SAN = IP:10.10.22.13, IP:10.10.33.13
```

Dua alamat itu wajib: VM2 memakai `10.10.22.13` (SEG-DB), VM4 memakai
`10.10.33.13` (SEG-MGMT), dan keduanya memakai `sslmode=verify-full`.

### Alamat lain

`SERVER_NAME` di `vm1.env`, `BASE_URL` di `vm2.env`, dan SAN sertifikat harus
memakai alamat yang sama. Contoh memakai hostname (hanya jika klien punya
entri `hosts` atau DNS):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCert.ps1 vm1 `
  -CommonName travel.lab.local `
  -San "DNS:travel.lab.local,IP:10.10.1.11"
```

Contoh menambah IP internal untuk tes dari SEG-APP (opsional):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCert.ps1 vm1 `
  -CommonName 10.10.1.11 `
  -San "IP:10.10.1.11,IP:10.10.11.11"
```

`BASE_URL` tetap memakai `10.10.1.11`; jangan mengharapkan POST/login berhasil
lewat IP internal karena origin CSRF terikat ke `BASE_URL`.

Nama file tetap `vm1.*` karena skrip TLS VM1 mengharapkan nama itu.

Hasil di `PkiDir`:

```text
<vm>.key   0600  private key server, disalin ke VM
<vm>.csr   0644  arsip CSR
<vm>.crt   0644  sertifikat server, disalin ke VM
```

Jika penandatanganan gagal (misalnya passphrase salah), `vmN.crt` dihapus dan
`vmN.key` + `vmN.csr` tetap ada. Jalankan ulang perintah yang sama; pasangan
key/CSR yang sudah ada akan dipakai ulang setelah dicek cocok.

## 3. Salin ke VM

Dari PowerShell di Windows (OpenSSH client bawaan Windows 10/11):

```powershell
# VM1
scp "$env:USERPROFILE\travel-pki\ca.crt" `
    "$env:USERPROFILE\travel-pki\vm1.crt" `
    "$env:USERPROFILE\travel-pki\vm1.key" `
    root@10.10.33.11:/root/pki/

# VM3
scp "$env:USERPROFILE\travel-pki\ca.crt" `
    "$env:USERPROFILE\travel-pki\vm3.crt" `
    "$env:USERPROFILE\travel-pki\vm3.key" `
    root@10.10.33.13:/root/pki/
```

VM2 dan VM4 hanya butuh `ca.crt`:

```powershell
scp "$env:USERPROFILE\travel-pki\ca.crt" root@10.10.33.12:/root/pki/
scp "$env:USERPROFILE\travel-pki\ca.crt" root@10.10.33.14:/root/pki/
```

Jika laptop tidak bisa menjangkau SEG-MGMT langsung, salin dulu ke VM4 lewat
jalur aman, lalu dari VM4 ke VM1–VM3. Jangan pernah mengirim private key lewat
chat, email, atau repo.

Di VM tujuan, rapikan mode file:

```bash
sudo install -d -m 0700 /root/pki
sudo chmod 0600 /root/pki/*.key
sudo chmod 0644 /root/pki/*.crt
```

Lalu jalankan skrip TLS VM:

- VM1: `vm1-proxy/20-tls.sh`
- VM2: `vm2-app/25-tls-ca.sh` (hanya `ca.crt`)
- VM3: `vm3-db/20-tls.sh`
- VM4: `vm4-backup/25-tls-ca.sh` (hanya `ca.crt`)

## Verifikasi

Di Windows, dari folder PKI:

```powershell
# CA
openssl x509 -in ca.crt -noout -subject -dates -fingerprint -sha256

# Isi dan SAN sertifikat
openssl x509 -in vm1.crt -noout -subject -issuer -dates -ext subjectAltName
openssl x509 -in vm3.crt -noout -ext subjectAltName

# Rantai ke CA
openssl verify -CAfile ca.crt vm1.crt
openssl verify -CAfile ca.crt vm3.crt

# Cert cocok dengan key
openssl x509 -in vm1.crt -noout -pubkey | openssl sha256
openssl pkey -in vm1.key -pubout     | openssl sha256
```

Skrip `New-TravelCert.ps1` sudah menjalankan pemeriksaan rantai, kecocokan
public key, dan `-checkhost`/`-checkip` untuk setiap SAN sebelum mencetak
perintah penyalinan.

## Larangan

- Jangan membuat CA atau menyimpan `ca.key` di VM mana pun.
- Jangan menaruh `ca.key` atau `vmN.key` di repo, chat, email, snapshot VM,
  atau backup VM4.
- Jangan menyimpan folder PKI di OneDrive/Dropbox/Google Drive.
- Jangan memakai `-nodes` untuk key CA. Skrip CA selalu memakai passphrase;
  `-nodes` hanya untuk key server yang harus start tanpa interaksi.
- Jangan memakai `verify-full` di aplikasi jika SAN sertifikat tidak memuat
  alamat yang dipakai DSN.

## Skrip POSIX (referensi)

File `make-ca.sh`, `make-csr.sh`, `make-cert.sh`, dan `sign-cert.sh` di folder
ini adalah versi POSIX/Linux-WSL yang lama. Jalur deployment yang dipakai
sekarang ada di `windows/` dan tidak membutuhkan WSL atau Git Bash.
