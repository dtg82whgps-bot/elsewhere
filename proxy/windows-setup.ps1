# Elsewhere: Windows installer
# Runs your Elsewhere proxy on this PC and gives it a private HTTPS link through Tailscale,
# which only your own devices (signed in to your Tailscale account) can open.
#
# How to run: open PowerShell as Administrator and paste:
#   irm https://raw.githubusercontent.com/dtg82whgps-bot/elsewhere/claude/quirky-volta-mcdhz7/proxy/windows-setup.ps1 | iex
#
# Run it again any time to update Elsewhere or change the password.

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"   # makes downloads much faster

$Branch     = "claude/quirky-volta-mcdhz7"
$ZipUrl     = "https://codeload.github.com/dtg82whgps-bot/elsewhere/zip/refs/heads/$Branch"
$InstallDir = Join-Path $env:LOCALAPPDATA "Elsewhere"
$ProxyDir   = Join-Path $InstallDir "proxy"
$TaskName   = "Elsewhere"
$Port       = 8080

function Say($text, $color = "Cyan") { Write-Host ""; Write-Host $text -ForegroundColor $color }
function Refresh-Path {
  $env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User")
}
function Stop-Here($text) { Say $text "Red"; Write-Host "Nothing else was changed. Fix that, then run the installer again."; throw "Elsewhere setup stopped." }

# ---------- checks ----------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { Stop-Here "Please run PowerShell as Administrator: right-click the Start button, choose 'Terminal (Admin)' or 'Windows PowerShell (Admin)'." }
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Stop-Here "winget is missing. Install 'App Installer' from the Microsoft Store, then try again." }

Say "Elsewhere setup" "Magenta"
Write-Host "This installs Node.js and Tailscale (if needed), sets your password, and starts Elsewhere."

# ---------- Node.js ----------
Refresh-Path
$node = Get-Command node -ErrorAction SilentlyContinue
$nodeOk = $false
if ($node) { $nodeOk = [int]((& node -p "process.versions.node.split('.')[0]")) -ge 18 }
if (-not $nodeOk) {
  Say "Installing Node.js..."
  winget install -e --id OpenJS.NodeJS.LTS --accept-source-agreements --accept-package-agreements --silent
  Refresh-Path
}
$NodeExe = (Get-Command node -ErrorAction SilentlyContinue).Source
if (-not $NodeExe) { $NodeExe = Join-Path $env:ProgramFiles "nodejs\node.exe" }
if (-not (Test-Path $NodeExe)) { Stop-Here "Node.js didn't install. Install the LTS version from https://nodejs.org" }
$NpmCmd = Join-Path (Split-Path $NodeExe) "npm.cmd"

# ---------- Tailscale ----------
$Tailscale = Join-Path $env:ProgramFiles "Tailscale\tailscale.exe"
if (-not (Test-Path $Tailscale)) {
  Say "Installing Tailscale..."
  winget install -e --id Tailscale.Tailscale --accept-source-agreements --accept-package-agreements --silent
}
if (-not (Test-Path $Tailscale)) { Stop-Here "Tailscale didn't install. Install it from https://tailscale.com/download" }

$state = ""
try { $state = (& $Tailscale status --json | ConvertFrom-Json).BackendState } catch {}
if ($state -ne "Running") {
  Say "Sign in to Tailscale. A browser window will open: use the SAME account as the Tailscale app on your iPhone."
  & $Tailscale up
}

# ---------- download Elsewhere ----------
Say "Downloading Elsewhere..."
$keep = $null
$pwFile = Join-Path $ProxyDir "password.json"
if (Test-Path $pwFile) { $keep = Get-Content $pwFile -Raw }
Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue | Stop-ScheduledTask -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Where-Object { $_.CommandLine -like "*server.js*--local*" } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

$tmp = Join-Path $env:TEMP ("elsewhere-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $tmp | Out-Null
$zip = Join-Path $tmp "elsewhere.zip"
Invoke-WebRequest -Uri $ZipUrl -OutFile $zip -UseBasicParsing
Expand-Archive -Path $zip -DestinationPath $tmp
$src = Get-ChildItem -Path $tmp -Directory | Select-Object -First 1
if (Test-Path $InstallDir) { Remove-Item $InstallDir -Recurse -Force }
Move-Item -Path $src.FullName -Destination $InstallDir
Remove-Item $tmp -Recurse -Force

Say "Installing Elsewhere's parts (this can take a minute)..."
Push-Location $ProxyDir
& $NpmCmd ci --omit=dev --no-audit --no-fund
if ($LASTEXITCODE -ne 0) { Pop-Location; Stop-Here "Installing Elsewhere's parts failed. Check your internet connection." }
Pop-Location

# ---------- password ----------
$setNew = $true
if ($keep) {
  Set-Content -Path $pwFile -Value $keep -NoNewline
  $answer = Read-Host "Keep your current Elsewhere password? (Y/n)"
  if ($answer -notmatch '^[nN]') { $setNew = $false }
}
while ($setNew) {
  $a = Read-Host "Choose your Elsewhere password (8+ characters)" -AsSecureString
  $b = Read-Host "Type it again" -AsSecureString
  $pa = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($a))
  $pb = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($b))
  if ($pa -ne $pb) { Write-Host "Those didn't match. Try again." -ForegroundColor Yellow; continue }
  if ($pa.Length -lt 8) { Write-Host "Use at least 8 characters. Try again." -ForegroundColor Yellow; continue }
  $env:ELSEWHERE_PW = $pa
  $json = & $NodeExe -e "const c=require('crypto');const s=c.randomBytes(16).toString('hex');process.stdout.write(JSON.stringify({salt:s,hash:c.scryptSync(process.env.ELSEWHERE_PW,s,64).toString('hex')}))"
  Remove-Item Env:ELSEWHERE_PW
  $pa = $null; $pb = $null
  Set-Content -Path $pwFile -Value $json -NoNewline
  $setNew = $false
}
# Only your Windows account (and the system) can read the password file.
icacls $pwFile /inheritance:r /grant:r "$($env:USERNAME):(R,W)" "SYSTEM:(F)" "Administrators:(F)" | Out-Null

# ---------- run in the background, starting with Windows ----------
Say "Setting Elsewhere to start automatically with Windows..."
$action    = New-ScheduledTaskAction -Execute $NodeExe -Argument "server.js --local" -WorkingDirectory $ProxyDir
$trigger   = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType S4U -RunLevel Limited
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
               -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
  -Description "Elsewhere personal proxy (only reachable through your Tailscale)" -Force | Out-Null
Start-ScheduledTask -TaskName $TaskName

$up = $false
foreach ($i in 1..30) {
  Start-Sleep -Seconds 1
  try { Invoke-WebRequest -Uri "http://127.0.0.1:$Port/login" -UseBasicParsing -TimeoutSec 2 | Out-Null; $up = $true; break } catch {}
}
if (-not $up) { Stop-Here "Elsewhere didn't start. Open Task Scheduler, find 'Elsewhere', and check its 'Last Run Result'." }

# ---------- private HTTPS link through Tailscale ----------
Say "Creating your private HTTPS link..."
Write-Host "If Tailscale asks you to enable HTTPS, open the link it shows, click Enable, then come back here."
& $Tailscale serve --bg $Port
if ($LASTEXITCODE -ne 0) { Stop-Here "Tailscale couldn't create the link. Run the installer again after enabling HTTPS in Tailscale." }
$dns = ((& $Tailscale status --json | ConvertFrom-Json).Self.DNSName).TrimEnd(".")
$url = "https://$dns"

# ---------- optional: exit node ----------
$exit = Read-Host "Also let your iPhone send ALL its internet through this PC (Tailscale 'exit node')? (y/N)"
if ($exit -match '^[yY]') {
  & $Tailscale set --advertise-exit-node
  Write-Host "Almost done: approve it at https://login.tailscale.com/admin/machines (click '...' on this PC > Edit route settings > Use as exit node)."
}

# ---------- keep the PC awake ----------
$awake = Read-Host "Stop this PC from going to sleep while plugged in, so Elsewhere stays reachable? (Y/n)"
if ($awake -notmatch '^[nN]') { powercfg /change standby-timeout-ac 0 }

Set-Clipboard -Value $url
Say "All done!" "Green"
Write-Host "Your Elsewhere link (copied to your clipboard):"
Write-Host "  $url" -ForegroundColor Green
Write-Host ""
Write-Host "On your iPhone: open the Tailscale app and make sure it's connected, then open that link in Safari."
Write-Host "Only devices signed in to your Tailscale account can open it."
