<#
.SYNOPSIS
    Buat private key + CSR + sertifikat server untuk VM1/VM3 di Windows.

.DESCRIPTION
    Dijalankan di laptop/PC Windows yang menyimpan ca.key. Tidak ada langkah
    PKI yang dijalankan di VM. Hasil di PkiDir:
      <nama>.key  private key server, disalin ke VM tujuan
      <nama>.csr  arsip CSR
      <nama>.crt  sertifikat server, disalin ke VM tujuan

    Nama vm1 dan vm3 memakai preset lab:
      vm1: CN 10.10.1.11, SAN IP:10.10.1.11
      vm3: CN 10.10.22.13, SAN IP:10.10.22.13,IP:10.10.33.13

    Untuk nama/host lain, isi -CommonName dan -San. Passphrase ca.key
    ditanyakan sekali. Untuk otomatisasi/tes, set TRAVEL_CA_PASSPHRASE.

    Jalankan di PowerShell biasa (bukan ISE):

      powershell -NoProfile -ExecutionPolicy Bypass -File .\New-TravelCert.ps1 vm1

.EXAMPLE
    .\New-TravelCert.ps1 vm1
    .\New-TravelCert.ps1 vm3

.EXAMPLE
    # Hostname hanya cocok jika klien memakai entri hosts/DNS.
    .\New-TravelCert.ps1 vm1 -CommonName travel.lab.local `
        -San "DNS:travel.lab.local,IP:10.10.1.11"

.NOTES
    Manual (tanpa skrip), dari PowerShell di folder kerja PKI:
      openssl req -new -newkey rsa:3072 -nodes -keyout vm1.key -out vm1.csr -subj "/CN=10.10.1.11" -addext "subjectAltName=IP:10.10.1.11"
      # buat vm1.ext berisi: subjectAltName, basicConstraints=CA:FALSE,
      # keyUsage=digitalSignature,keyEncipherment, extendedKeyUsage=serverAuth
      openssl x509 -req -in vm1.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 365 -sha256 -extfile vm1.ext -out vm1.crt
      openssl verify -CAfile ca.crt vm1.crt
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidatePattern('^[A-Za-z0-9_-]+$')]
    [string]$Name,

    [string]$CommonName,
    [string]$San,

    [string]$PkiDir,
    [int]$Days = 365,
    [int]$KeyBits = 3072
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'pki-common.ps1')

$PkiDir = Resolve-PkiDir -PkiDir $PkiDir
$openssl = Get-OpenSslPath

$presets = @{
    vm1 = @{ CommonName = '10.10.1.11'; San = 'IP:10.10.1.11' }
    vm3 = @{ CommonName = '10.10.22.13'; San = 'IP:10.10.22.13,IP:10.10.33.13' }
}
if ($presets.ContainsKey($Name)) {
    if (-not $CommonName) { $CommonName = $presets[$Name].CommonName }
    if (-not $San) { $San = $presets[$Name].San }
}
if (-not $CommonName -or -not $San) {
    throw "untuk nama selain vm1/vm3, isi -CommonName dan -San"
}

$sanEntries = @($San.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($sanEntries.Count -eq 0) { throw "San kosong" }
foreach ($entry in $sanEntries) {
    if ($entry -notmatch '^(DNS|IP):[^,]+$') {
        throw "San tidak valid: '$entry' (contoh: DNS:host,IP:10.0.0.1)"
    }
}
$San = $sanEntries -join ','

if ($Days -lt 1) { throw "Days harus lebih besar dari 0" }
if ($KeyBits -lt 2048) { throw "KeyBits minimal 2048" }

$caKey = Join-Path $PkiDir 'ca.key'
$caCrt = Join-Path $PkiDir 'ca.crt'
$caSrl = Join-Path $PkiDir 'ca.srl'
$keyPath = Join-Path $PkiDir "$Name.key"
$csrPath = Join-Path $PkiDir "$Name.csr"
$crtPath = Join-Path $PkiDir "$Name.crt"

if (-not (Test-Path -LiteralPath $caKey)) { throw "ca.key tidak ada di $PkiDir; jalankan New-TravelCA.ps1 dulu" }
if (-not (Test-Path -LiteralPath $caCrt)) { throw "ca.crt tidak ada di $PkiDir; jalankan New-TravelCA.ps1 dulu" }
if (Test-Path -LiteralPath $crtPath) { throw "$crtPath sudah ada; jangan ditimpa" }

Assert-SafePkiLocation -PkiDir $PkiDir

if ((Test-Path -LiteralPath $keyPath) -or (Test-Path -LiteralPath $csrPath)) {
    if (-not ((Test-Path -LiteralPath $keyPath) -and (Test-Path -LiteralPath $csrPath))) {
        throw "$Name.key/.csr hanya ada salah satu; periksa $PkiDir sebelum lanjut"
    }

    Write-Step "memakai key + CSR yang sudah ada untuk $Name"
    $csrPub = (& $openssl req -in $csrPath -noout -pubkey) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "gagal membaca $csrPath" }
    $keyPub = (& $openssl pkey -in $keyPath -pubout) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "gagal membaca $keyPath" }
    if ($csrPub -ne $keyPub) { throw "public key $Name.key tidak cocok dengan $Name.csr" }
} else {
    Write-Step "membuat key $KeyBits-bit dan CSR untuk $Name"
    & $openssl req -new -newkey "rsa:$KeyBits" -nodes `
        -keyout $keyPath -out $csrPath `
        -subj "/CN=$CommonName" `
        -addext "subjectAltName=$San"
    if ($LASTEXITCODE -ne 0) { throw "pembuatan key/CSR gagal" }
}

$extFile = [IO.Path]::GetTempFileName()
try {
    $extLines = @(
        "subjectAltName=$San"
        'basicConstraints=CA:FALSE'
        'keyUsage=digitalSignature,keyEncipherment'
        'extendedKeyUsage=serverAuth'
        'subjectKeyIdentifier=hash'
        'authorityKeyIdentifier=keyid,issuer'
    )
    Set-Content -LiteralPath $extFile -Value $extLines -Encoding ASCII

    Write-Step "menandatangani $Name selama $Days hari"
    $passVar = Get-CaPassphraseVariable
    try {
        & $openssl x509 -req -in $csrPath -CA $caCrt -CAkey $caKey `
            -CAcreateserial -CAserial $caSrl -days $Days -sha256 `
            -extfile $extFile -out $crtPath -passin "env:$passVar"
        if ($LASTEXITCODE -ne 0) {
            if (Test-Path -LiteralPath $crtPath) { Remove-Item -LiteralPath $crtPath -Force }
            throw "penandatanganan gagal"
        }
    } finally {
        Clear-CaPassphrase -VariableName $passVar
    }
} finally {
    Remove-Item -LiteralPath $extFile -Force -ErrorAction SilentlyContinue
}

Write-Step "memeriksa sertifikat"
& $openssl x509 -in $crtPath -noout -subject -issuer -dates -ext subjectAltName
if ($LASTEXITCODE -ne 0) { throw "gagal membaca $crtPath" }

& $openssl verify -CAfile $caCrt $crtPath
if ($LASTEXITCODE -ne 0) { throw "openssl verify gagal" }

$csrPub = (& $openssl req -in $csrPath -noout -pubkey) -join "`n"
$crtPub = (& $openssl x509 -in $crtPath -noout -pubkey) -join "`n"
$keyPub = (& $openssl pkey -in $keyPath -pubout) -join "`n"
if ($csrPub -ne $crtPub -or $keyPub -ne $crtPub) {
    throw "public key key/CSR/sertifikat tidak cocok"
}

foreach ($entry in $San.Split(',')) {
    if ($entry.StartsWith('DNS:')) {
        $expected = $entry.Substring(4)
        & $openssl x509 -in $crtPath -noout -checkhost $expected | Out-Null
    } elseif ($entry.StartsWith('IP:')) {
        $expected = $entry.Substring(3)
        & $openssl x509 -in $crtPath -noout -checkip $expected | Out-Null
    } else {
        continue
    }
    if ($LASTEXITCODE -ne 0) { throw "SAN $entry tidak ada di sertifikat" }
}

$targetIp = switch ($Name) {
    'vm1' { '10.10.33.11' }
    'vm3' { '10.10.33.13' }
    default { '<alamat-VM>' }
}

Write-Host ""
Write-Host "Sertifikat siap: $crtPath"
Write-Host ""
Write-Host "Salin ke VM tujuan dari PowerShell:"
Write-Host "  scp `"$caCrt`" `"$crtPath`" `"$keyPath`" root@${targetIp}:/root/pki/"
Write-Host ""
Write-Host "Di VM tujuan, rapikan mode file:"
Write-Host "  sudo install -d -m 0700 /root/pki"
Write-Host "  sudo chmod 0600 /root/pki/*.key"
Write-Host "  sudo chmod 0644 /root/pki/*.crt"
