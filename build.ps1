# Run from Windows PowerShell or pwsh. Default output uses an isolated test ID.
[CmdletBinding()]
param(
    [switch]$Production,
    [switch]$SkipTests,
    [switch]$KeepIntermediates
)

$ErrorActionPreference = 'Stop'
Push-Location -LiteralPath $PSScriptRoot
$previousVariant = $env:COMIC_TEST_BUILD
$previousProperty = $env:ORG_GRADLE_PROJECT_comicTest
$started = $false

function Invoke-ComicFlutter {
    & flutter @args
    if ($LASTEXITCODE -ne 0) { throw "Flutter failed with code $LASTEXITCODE" }
}

try {
    Get-Command flutter -ErrorAction Stop | Out-Null
    $started = $true
    $env:COMIC_TEST_BUILD = if ($Production) { 'false' } else { 'true' }
    $env:ORG_GRADLE_PROJECT_comicTest = $env:COMIC_TEST_BUILD
    Invoke-ComicFlutter pub get
    if (-not $SkipTests) {
        Invoke-ComicFlutter analyze --no-pub
        Invoke-ComicFlutter test --no-pub
    }
    Invoke-ComicFlutter build apk --release --no-pub --split-per-abi --target-platform android-arm64
    if ($Production) {
        Write-Warning 'The production APK requires the original developer signing key before installation.'
    } else {
        Write-Host 'Local test APK uses the local Android debug certificate.'
    }
    $output = Get-Item -LiteralPath 'build/app/outputs/flutter-apk/app-arm64-v8a-release.apk'
    if (!$output.Length) { throw 'No ARM64 APK was produced.' }
    $output | Select-Object FullName, Length
} finally {
    $env:COMIC_TEST_BUILD = $previousVariant
    $env:ORG_GRADLE_PROJECT_comicTest = $previousProperty
    Pop-Location
    if ($started -and -not $KeepIntermediates) {
        try {
            & (Join-Path $PSScriptRoot 'tool/clean_generated.ps1')
        } catch {
            Write-Warning "Some intermediates were retained. $($_.Exception.Message)"
        }
    }
}
