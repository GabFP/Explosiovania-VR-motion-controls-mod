# Installs (or updates) the VR mod. Use -Uninstall to remove it.
# -GamePath is only needed if the game is not found automatically.
param([string]$GamePath, [switch]$Uninstall)
$ErrorActionPreference = 'Stop'

if (-not $GamePath) {
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if ($steam) {
        $libraries = @($steam)
        $vdf = "$steam\steamapps\libraryfolders.vdf"
        if (Test-Path -LiteralPath $vdf) {
            $libraries += Select-String -LiteralPath $vdf -Pattern '"path"\s+"([^"]+)"' |
                ForEach-Object { $_.Matches[0].Groups[1].Value -replace '\\\\', '\' }
        }
        $GamePath = $libraries | ForEach-Object { "$_\steamapps\common\Explosiovania" } |
            Where-Object { Test-Path -LiteralPath "$_\Explosiovania.exe" } | Select-Object -First 1
    }
}
if (-not $GamePath -or -not (Test-Path -LiteralPath "$GamePath\Explosiovania.exe")) {
    throw 'Explosiovania.exe not found. Run again with -GamePath "D:\...\Explosiovania".'
}
$GamePath = (Resolve-Path -LiteralPath $GamePath).Path.TrimEnd('\')

$mod = Join-Path $GamePath 'explosiovania_vr'
$cfg = Join-Path $GamePath 'override.cfg'
$ours = (Test-Path -LiteralPath $cfg) -and (Select-String -LiteralPath $cfg -Pattern 'ExplosiovaniaVR=' -Quiet)
if ((Test-Path -LiteralPath $cfg) -and -not $ours) {
    throw "$cfg already exists and belongs to something else, so nothing was changed."
}

if ($Uninstall) {
    if ($ours) { Remove-Item -LiteralPath $cfg }
    foreach ($f in 'explosiovania_vr.gd', 'hands.gd', 'ui.gd') {
        if (Test-Path -LiteralPath "$mod\$f") { Remove-Item -LiteralPath "$mod\$f" }
    }
    if ((Test-Path -LiteralPath $mod) -and -not (Get-ChildItem -LiteralPath $mod -Force)) { Remove-Item -LiteralPath $mod }
    Write-Host "VR mod removed from $GamePath"
    return
}

New-Item -ItemType Directory -Force -Path $mod | Out-Null
Copy-Item -Path "$PSScriptRoot\explosiovania_vr\*.gd" -Destination $mod -Force

$script = ($mod -replace '\\', '/') + '/explosiovania_vr.gd'
$text = @"
; Explosiovania VR mod. To remove it, delete this file and the explosiovania_vr folder.
; To play flat for a while, add  --xr-mode off  to the game's Steam launch options.

[xr]
openxr/enabled=true
openxr/startup_alert=false
shaders/enabled=true

[rendering]
rendering_device/driver.windows="vulkan"

[autoload]
ExplosiovaniaVR="*$script"
"@
[IO.File]::WriteAllText($cfg, $text, (New-Object Text.UTF8Encoding $false))
Write-Host "VR mod installed in $GamePath"
Write-Host 'Start SteamVR, put the headset on, then press Play in Steam.'
