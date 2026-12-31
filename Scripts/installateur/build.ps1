# Fabrique « CYBER WATCH Installateur.exe » : WatchBridge à une version fixe, plus nos changements.
param([Parameter(Mandatory)][string]$Ipa, [Parameter(Mandatory)][string]$Out, [string]$Work = "$env:RUNNER_TEMP\wb")
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$commit = '712a855037cf5014f69d36944b3569dd9b8c47fb'
$here = $PSScriptRoot
$Ipa = (Resolve-Path $Ipa).Path
if (-not (Test-Path "$Work\.git")) {
    git -c core.autocrlf=false clone -q https://github.com/AdminZachary/WatchBridge $Work
}
Push-Location $Work
try {
    git config core.autocrlf false
    git checkout -q $commit
    git apply --whitespace=nowarn "$here\watchbridge.patch"
    Copy-Item $Ipa src-tauri\CyberWatch.ipa
    # Compile et passe les tests des deux parties (celle du programme et celle de la signature).
    ./scripts/Build-Windows.ps1 -BuildExecutable
    New-Item -ItemType Directory -Force $Out | Out-Null
    Copy-Item artifacts\windows\WatchBridge.exe "$Out\CYBER WATCH Installateur.exe"
    Copy-Item artifacts\windows\LICENSES.zip, LICENSE, LICENSE-BRANDING, THIRD_PARTY_NOTICES.md $Out
    Copy-Item "$here\LISEZ-MOI.txt" $Out
} finally { Pop-Location }
