# Ouvre le programme fabriqué et photographie l'écran : il doit démarrer et rester ouvert.
param([Parameter(Mandatory)][string]$Exe, [Parameter(Mandatory)][string]$Image)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$app = Start-Process $Exe -PassThru
Start-Sleep 20
if ($app.HasExited) { throw "Le programme s'est fermé seul (code $($app.ExitCode))" }
$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$photo = New-Object System.Drawing.Bitmap $b.Width, $b.Height
[System.Drawing.Graphics]::FromImage($photo).CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
$photo.Save($Image)
$app.Refresh()
Write-Output "Fenêtre : $($app.MainWindowTitle), $($b.Width)x$($b.Height)"
Get-ChildItem "$env:APPDATA\com.carlitack.cyberwatch.installateur" -Recurse -File | ForEach-Object { "$($_.FullName) $($_.Length)" }
Get-Content "$env:APPDATA\com.carlitack.cyberwatch.installateur\logs\*" -Tail 30
Stop-Process -Id $app.Id -Force
