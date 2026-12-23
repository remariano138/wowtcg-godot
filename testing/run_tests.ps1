# Lance les suites de tests headless.
# Godot est cherché dans cet ordre : variable d'environnement GODOT, `godot` dans le PATH,
# dossiers courants (Steam, X:\Godot, Bureau...), puis question posée une seule fois.
# Usage : .\testing\run_tests.ps1            (toutes les suites)
#         .\testing\run_tests.ps1 scenarios  (suites dont le nom contient "scenarios")
param([string]$Filter = "")

$root = Split-Path $PSScriptRoot -Parent
# Dossiers courants, un niveau de sous-dossier compris. Plusieurs versions : la plus recente gagne.
function Find-Godot {
    $dirs = @(
        "${env:ProgramFiles(x86)}\Steam\steamapps\common\Godot Engine",
        "$env:ProgramFiles\Godot", "$env:LOCALAPPDATA\Programs\Godot",
        "$env:USERPROFILE\Godot", "$env:USERPROFILE\Downloads",
        [Environment]::GetFolderPath("Desktop")
    )
    $dirs += Get-PSDrive -PSProvider FileSystem | ForEach-Object { "$($_.Root)Godot" }
    $dirs = $dirs | Where-Object { Test-Path $_ -ErrorAction SilentlyContinue }
    if (-not $dirs) { return }
    Get-ChildItem $dirs -Filter "Godot*.exe" -File -Recurse -Depth 1 -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notlike "*_console*" -and $_.Name -notmatch '_v[1-3]\.' } |
        Sort-Object { if ($_.Name -match '_v(\d+(\.\d+)+)') { [version]$Matches[1] } else { [version]"0.0" } } -Descending |
        Select-Object -First 1 -ExpandProperty FullName
}

$godot = $env:GODOT
if ($godot -and -not (Test-Path $godot -PathType Leaf)) {
    Write-Host "GODOT pointe vers un fichier absent ($godot) : recherche automatique."
    $godot = $null
}
if (-not $godot) {
    $cmd = Get-Command godot -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $godot = $cmd.Source }
}
if (-not $godot) { $godot = Find-Godot }
# Rien trouve : demander une fois et retenir la reponse (jamais en CI, ou personne ne repondrait).
if (-not $godot -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected) {
    $answer = (Read-Host "Godot introuvable. Chemin complet de l'executable Godot").Trim('" ')
    if ($answer -and (Test-Path $answer -PathType Leaf)) {
        $godot = $answer
        $env:GODOT = $godot
        [Environment]::SetEnvironmentVariable("GODOT", $godot, "User")
        Write-Host "Chemin retenu dans la variable GODOT."
    }
}
if (-not $godot) {
    Write-Host "Godot introuvable. Definir la variable GODOT, par ex. :"
    Write-Host '  [Environment]::SetEnvironmentVariable("GODOT", "D:\Godot\Godot_v4.7.2-stable_win64.exe", "User")'
    exit 2
}
Write-Host "Godot : $godot"

# .godot/ est ignore par git : un import rafraichit le cache des class_name (clone frais).
Start-Process $godot -ArgumentList '--headless', '--path', "`"$root`"", '--import' -NoNewWindow -Wait -RedirectStandardOutput (Join-Path ([IO.Path]::GetTempPath()) "godot_import.txt") | Out-Null

$suites = Get-ChildItem "$root\testing\headless" -Filter "test_*.tscn" | Where-Object { $_.Name -like "*$Filter*" }
$failed = @()
foreach ($s in $suites) {
    $out = Join-Path ([IO.Path]::GetTempPath()) "godot_$($s.BaseName).txt"
    $p = Start-Process $godot -ArgumentList '--headless', '--path', "`"$root`"", "res://testing/headless/$($s.Name)" `
        -NoNewWindow -Wait -PassThru -RedirectStandardOutput $out
    $summary = Get-Content $out | Select-String "^=== .*passed" | Select-Object -Last 1
    Write-Host ("{0,-24} {1}" -f $s.BaseName, $summary)
    if ($p.ExitCode -ne 0) { $failed += $s.BaseName; Get-Content $out | Select-String "^\s*FAIL" | Write-Host }
}
if ($failed) { Write-Host "ECHEC : $($failed -join ', ')"; exit 1 }
Write-Host "Toutes les suites passent."
