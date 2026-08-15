<#
.SYNOPSIS
  Build wrapper untuk Zasha Mitra - generate lib/core/build_info.dart
  otomatis dari git sebelum menjalankan `flutter build`.

.DESCRIPTION
  Ganti kebiasaan lama:
      flutter build apk --release
  dengan:
      .\build.ps1
  (atau .\build.ps1 -Target appbundle, .\build.ps1 apk --split-per-abi, dst)

  Sebelum build, script ini:
    1. Jalankan `git rev-list --count HEAD` untuk commit count.
    2. Tulis ulang lib/core/build_info.dart dengan angka itu.
    3. Jalankan `flutter build <Target> --release <ExtraArgs>`.

  Aman dijalankan berulang kali - cuma overwrite 1 file kecil (build_info.dart)
  dengan konten deterministik, tidak menyentuh git (tidak commit/push apa pun).

.PARAMETER Target
  Target build Flutter - default "apk". Bisa diisi "appbundle", "ios", dll
  (apa pun yang diterima `flutter build <target>`).

.PARAMETER ExtraArgs
  Argumen tambahan diteruskan apa adanya ke `flutter build`, mis.
  --split-per-abi, --flavor, --dart-define=..., dll. Isi "-SkipBuild" untuk
  cuma generate build_info.dart tanpa build APK.

.EXAMPLE
  .\build.ps1
  # setara: flutter build apk --release (+ build_info.dart auto-update)

.EXAMPLE
  .\build.ps1 -Target appbundle

.EXAMPLE
  .\build.ps1 apk --split-per-abi

.EXAMPLE
  .\build.ps1 -SkipBuild
  # cuma update build_info.dart, tanpa build APK
#>

param(
    [string]$Target = "apk",

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

$ErrorActionPreference = "Stop"

# Selalu jalan relatif ke lokasi script ini (root repo), bukan cwd
# terminal saat ini - supaya aman dipanggil dari mana saja.
$repoRoot = $PSScriptRoot
Set-Location $repoRoot

Write-Host "== Zasha Mitra - build wrapper ==" -ForegroundColor Cyan

# 1. Ambil commit count dari git.
try {
    $commitCount = (git rev-list --count HEAD 2>$null).Trim()
} catch {
    $commitCount = $null
}

if ([string]::IsNullOrWhiteSpace($commitCount) -or ($commitCount -notmatch '^\d+$')) {
    Write-Host "  git rev-list gagal / bukan git repo - kCommitCount fallback ke 0." -ForegroundColor Yellow
    $commitCount = "0"
}

Write-Host "  Commit count: $commitCount"

# 2. Tulis ulang lib/core/build_info.dart.
$buildInfoPath = Join-Path $repoRoot "lib\core\build_info.dart"
$buildInfoContent = @"
/// Info build - dipakai tampilkan versi app di menu Akun (format
/// "v{versionName},{commitCount}").
///
/// FILE INI AUTO-GENERATED oleh build.ps1 (root repo) - JANGAN edit manual,
/// perubahan bakal ketimpa build berikutnya. Generate ulang manual (tanpa
/// build APK) via:
///   .\build.ps1 -SkipBuild
const int kCommitCount = $commitCount;
"@

Set-Content -Path $buildInfoPath -Value $buildInfoContent -Encoding utf8 -NoNewline
Write-Host "  build_info.dart diperbarui: kCommitCount = $commitCount" -ForegroundColor Green

# 3. Jalankan flutter build (skip kalau -SkipBuild ada di ExtraArgs - buat
# kebutuhan "generate doang, jangan build", mis. dipanggil dari CI/script lain).
if ($ExtraArgs -contains "-SkipBuild") {
    Write-Host "  -SkipBuild diberikan - build_info.dart sudah diperbarui, build APK dilewati." -ForegroundColor Yellow
    exit 0
}

Write-Host "== Menjalankan: flutter build $Target --release $ExtraArgs ==" -ForegroundColor Cyan
& flutter build $Target --release @ExtraArgs
exit $LASTEXITCODE
