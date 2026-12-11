# ============================================================================
# pki-common.ps1 - helper untuk skrip PKI Windows travel-app.
#
# File ini TIDAK dijalankan sendiri. Skrip New-TravelCA.ps1 dan
# New-TravelCert.ps1 memuatnya dengan:
#
#   . (Join-Path $PSScriptRoot 'pki-common.ps1')
#
# Semua fungsi kecil dan eksplisit supaya mudah diketik ulang / diperiksa.
# ============================================================================

function Write-Step {
    param([string]$Message)
    Write-Host ""
    Write-Host "==> $Message"
}

function Get-OpenSslPath {
    # Utamakan openssl yang ada di PATH, lalu lokasi umum di Windows.
    # 'openssl' dicoba lebih dulu supaya di WSL tidak memakai openssl.exe Windows.
    foreach ($name in @('openssl', 'openssl.exe')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }

    $candidates = New-Object System.Collections.Generic.List[string]
    if ($env:ProgramFiles) {
        $candidates.Add((Join-Path $env:ProgramFiles 'Git\usr\bin\openssl.exe'))
        $candidates.Add((Join-Path $env:ProgramFiles 'OpenSSL-Win64\bin\openssl.exe'))
        $candidates.Add((Join-Path $env:ProgramFiles 'OpenSSL-Win32\bin\openssl.exe'))
    }
    if (${env:ProgramFiles(x86)}) {
        $candidates.Add((Join-Path ${env:ProgramFiles(x86)} 'Git\usr\bin\openssl.exe'))
    }
    if ($env:LOCALAPPDATA) {
        $candidates.Add((Join-Path $env:LOCALAPPDATA 'Programs\Git\usr\bin\openssl.exe'))
    }

    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }

    throw "openssl.exe tidak ditemukan. Install Git for Windows atau OpenSSL 3.x, lalu jalankan ulang."
}

function Resolve-PkiDir {
    param([string]$PkiDir)

    if (-not $PkiDir) {
        if ($env:USERPROFILE) {
            $PkiDir = Join-Path $env:USERPROFILE 'travel-pki'
        } elseif ($HOME) {
            $PkiDir = Join-Path $HOME 'travel-pki'
        } else {
            $PkiDir = Join-Path (Get-Location) 'travel-pki'
        }
    }

    return [IO.Path]::GetFullPath($PkiDir)
}

function Assert-SafePkiLocation {
    param([string]$PkiDir)

    if ($PkiDir -match '^\\\\') {
        Write-Warning "PkiDir berada di share jaringan: $PkiDir. Private key harus di disk lokal terenkripsi."
    }
    if ($PkiDir -match '(?i)OneDrive|Dropbox|Google Drive') {
        Write-Warning "PkiDir terlihat tersinkron cloud: $PkiDir. Pindahkan ke folder lokal, mis. C:\Users\<nama>\travel-pki."
    }
}

function Get-CaPassphraseVariable {
    # Kembalikan nama environment variable sementara yang berisi passphrase.
    # TRAVEL_CA_PASSPHRASE dipakai untuk otomatisasi/tes; jika tidak ada,
    # pengguna diminta sekali lewat prompt aman.
    $targetVar = 'TRAVEL_OPENSSL_PASS'

    if ($env:TRAVEL_CA_PASSPHRASE) {
        Set-Item -Path "Env:$targetVar" -Value $env:TRAVEL_CA_PASSPHRASE
    } else {
        $secure = Read-Host -AsSecureString -Prompt 'Passphrase ca.key'
        $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        try {
            $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
        } finally {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
        }
        if (-not $plain) { throw "passphrase kosong" }
        Set-Item -Path "Env:$targetVar" -Value $plain
        Remove-Variable -Name plain -ErrorAction SilentlyContinue
    }

    return $targetVar
}

function Clear-CaPassphrase {
    param([string]$VariableName)

    if ($VariableName) {
        Remove-Item -Path "Env:$VariableName" -ErrorAction SilentlyContinue
    }
}
