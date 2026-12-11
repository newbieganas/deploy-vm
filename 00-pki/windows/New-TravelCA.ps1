<#
.SYNOPSIS
    Buat root CA privat travel-app di Windows (offline).

.DESCRIPTION
    Dijalankan sekali di laptop/PC Windows, bukan di VM. Hasil di PkiDir:
      ca.key  private key CA, berpassphrase, JANGAN pernah disalin ke VM
      ca.crt  sertifikat CA, disalin ke VM1, VM2, VM3, VM4

    Script mencari openssl.exe di PATH, Git for Windows, dan folder OpenSSL
    umum. Passphrase ditanyakan sekali. Untuk otomatisasi/tes, set environment
    variable TRAVEL_CA_PASSPHRASE; jangan biarkan variabel itu menyala.

    Jalankan di PowerShell biasa (bukan ISE):

      powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCA.ps1

.EXAMPLE
    .\New-TravelCA.ps1

.EXAMPLE
    .\New-TravelCA.ps1 -PkiDir D:\travel-pki -Days 3650

.NOTES
    Manual (tanpa skrip), dari PowerShell di folder kerja PKI:
      openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -aes-256-cbc -out ca.key
      openssl req -x509 -new -sha256 -days 3650 -key ca.key -subj "/CN=Travel Lab Private CA/O=Ces Mangkati Lab" -addext "basicConstraints=critical,CA:TRUE,pathlen:0" -addext "keyUsage=critical,keyCertSign,cRLSign" -out ca.crt
      openssl x509 -in ca.crt -noout -subject -dates -fingerprint -sha256
#>
[CmdletBinding()]
param(
    [string]$PkiDir,
    [int]$Days = 3650
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'pki-common.ps1')

$PkiDir = Resolve-PkiDir -PkiDir $PkiDir
$openssl = Get-OpenSslPath
$caKey = Join-Path $PkiDir 'ca.key'
$caCrt = Join-Path $PkiDir 'ca.crt'

if ($Days -lt 1) { throw "Days harus lebih besar dari 0" }
if (Test-Path -LiteralPath $caKey) { throw "$caKey sudah ada; jangan ditimpa" }
if (Test-Path -LiteralPath $caCrt) { throw "$caCrt sudah ada; jangan ditimpa" }

Assert-SafePkiLocation -PkiDir $PkiDir
New-Item -ItemType Directory -Path $PkiDir -Force | Out-Null

Write-Host "openssl : $openssl"
Write-Step "membuat private key CA 4096-bit (berpassphrase)"

$passVar = Get-CaPassphraseVariable
try {
    & $openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -aes-256-cbc -pass "env:$passVar" -out $caKey
    if ($LASTEXITCODE -ne 0) { throw "pembuatan ca.key gagal" }

    Write-Step "membuat sertifikat root CA ($Days hari)"
    & $openssl req -x509 -new -sha256 -days $Days -key $caKey -passin "env:$passVar" `
        -subj '/CN=Travel Lab Private CA/O=Ces Mangkati Lab' `
        -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' `
        -addext 'keyUsage=critical,keyCertSign,cRLSign' `
        -out $caCrt
    if ($LASTEXITCODE -ne 0) { throw "pembuatan ca.crt gagal" }
} catch {
    if ((Test-Path -LiteralPath $caKey) -and -not (Test-Path -LiteralPath $caCrt)) {
        Remove-Item -LiteralPath $caKey -Force
        Write-Warning "ca.key yatim dihapus karena ca.crt gagal dibuat"
    }
    throw
} finally {
    Clear-CaPassphrase -VariableName $passVar
}

Write-Step "selesai"
& $openssl x509 -in $caCrt -noout -subject -issuer -dates -fingerprint -sha256
if ($LASTEXITCODE -ne 0) { throw "gagal membaca ca.crt" }

Write-Host ""
Write-Host "CA siap di $PkiDir"
Write-Host "  ca.key : $caKey  (berpassphrase - JANGAN disalin ke VM)"
Write-Host "  ca.crt : $caCrt  (disalin ke VM1, VM2, VM3, VM4)"
Write-Host ""
Write-Host "Langkah berikutnya, masih di Windows:"
Write-Host "  powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCert.ps1 vm1"
Write-Host "  powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCert.ps1 vm3"
