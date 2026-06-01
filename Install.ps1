#requires -Version 5.1
# Registers Spotlight to start with Windows, then launches it now.

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$vbs  = Join-Path $here 'Spotlight.vbs'

# 1) Startup shortcut
$startup  = [Environment]::GetFolderPath('Startup')
$lnkPath  = Join-Path $startup 'Spotlight.lnk'
$ws = New-Object -ComObject WScript.Shell
$sc = $ws.CreateShortcut($lnkPath)
$sc.TargetPath  = $vbs
$sc.WorkingDirectory = $here
$sc.Description = 'Spotlight launcher'
$sc.Save()
Write-Host "[OK] Autostart vytvoreno: $lnkPath" -ForegroundColor Green

# 2) Stop any running instance, then launch fresh
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*Spotlight.ps1*' } |
    ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force } catch {} }

Start-Process -FilePath 'wscript.exe' -ArgumentList "`"$vbs`""
Write-Host "[OK] Spotlight bezi. Stiskni Alt + Space." -ForegroundColor Green
