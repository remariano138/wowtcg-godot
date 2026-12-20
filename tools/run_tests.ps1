# Lance les suites de tests headless.
# Godot est cherché dans cet ordre : variable d'environnement GODOT, puis `godot` dans le PATH.
# Usage : .\tools\run_tests.ps1            (toutes les suites)
#         .\tools\run_tests.ps1 scenarios  (suites dont le nom contient "scenarios")
param([string]$Filter = "")

$root = Split-Path $PSScriptRoot -Parent
$godot = $env:GODOT
if (-not $godot) {
    $cmd = Get-Command godot -ErrorAction SilentlyContinue
    if ($cmd) { $godot = $cmd.Source }
}
if (-not $godot -or -not (Test-Path $godot)) {
    Write-Host "Godot introuvable. Definir la variable GODOT, par ex. :"
    Write-Host '  [Environment]::SetEnvironmentVariable("GODOT", "D:\Godot\Godot_v4.7.1-stable_win64.exe", "User")'
    exit 2
}

$suites = Get-ChildItem "$root\game_logic\tests" -Filter "test_*.tscn" | Where-Object { $_.Name -like "*$Filter*" }
$failed = @()
foreach ($s in $suites) {
    $out = Join-Path ([IO.Path]::GetTempPath()) "godot_$($s.BaseName).txt"
    $p = Start-Process $godot -ArgumentList '--headless', '--path', "`"$root`"", "res://game_logic/tests/$($s.Name)" `
        -NoNewWindow -Wait -PassThru -RedirectStandardOutput $out
    $summary = Get-Content $out | Select-String "^=== .*passed" | Select-Object -Last 1
    Write-Host ("{0,-24} {1}" -f $s.BaseName, $summary)
    if ($p.ExitCode -ne 0) { $failed += $s.BaseName; Get-Content $out | Select-String "^\s*FAIL" | Write-Host }
}
if ($failed) { Write-Host "ECHEC : $($failed -join ', ')"; exit 1 }
Write-Host "Toutes les suites passent."
