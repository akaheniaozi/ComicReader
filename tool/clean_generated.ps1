# Only this project's generated directories. No caller-supplied paths.
[CmdletBinding(SupportsShouldProcess)]
param()

$ErrorActionPreference = 'Stop'
$root = (Get-Item -LiteralPath (Split-Path -Parent $PSScriptRoot) -Force).FullName
if (!(Select-String -LiteralPath (Join-Path $root 'pubspec.yaml') -Pattern '^name:\s*bilimanga_reader\s*$' -Quiet)) {
    throw 'Not the ComicReader project.'
}

function Test-ComicGeneratedPath {
    param([string]$Path)
    $item = Get-Item -LiteralPath $Path -Force
    if (!$item.PSIsContainer -or $item.FullName -ne $Path) { return $false }
    for ($dir = $item; $null -ne $dir; $dir = $dir.Parent) {
        if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
        if ($dir.FullName -eq $root) { return $true }
    }
    return $false
}

# Preserve app/outputs (APK, mapping, logs and symbols), package metadata and SDK caches.
$generated = @(
    'build/app/intermediates', 'build/app/generated', 'build/app/kotlin', 'build/app/tmp',
    'build/jni', 'build/jni_flutter', 'build/native_assets', 'build/shared_preferences_android',
    'build/webview_flutter_android', 'build/test_cache', 'build/unit_test_assets',
    '.dart_tool/flutter_build', '.dart_tool/hooks_runner', 'android/.gradle'
)
$removed = 0
foreach ($relative in $generated) {
    $path = [IO.Path]::GetFullPath((Join-Path $root $relative))
    if (!(Test-Path -LiteralPath $path)) { continue }
    try {
        if (!(Test-ComicGeneratedPath $path)) { throw 'Unexpected path or link.' }
        $pending = New-Object 'System.Collections.Generic.Stack[string]'
        $pending.Push($path)
        while ($pending.Count) {
            foreach ($child in (Get-ChildItem -LiteralPath $pending.Pop() -Force)) {
                if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                    throw 'Contains a link.'
                }
                if ($child.PSIsContainer) { $pending.Push($child.FullName) }
            }
        }
        if ($PSCmdlet.ShouldProcess($path, 'Remove generated files')) {
            Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop
            $removed++
        }
    } catch {
        Write-Warning "Skipped $relative. $($_.Exception.Message)"
    }
}
Write-Host "Cleaned $removed generated directories."
