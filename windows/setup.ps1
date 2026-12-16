# Local run setup (dotnet run): downloads the mpv video engine (libmpv-2.dll) next to the project.
# Usage from the windows folder:  powershell -ExecutionPolicy Bypass -File .\setup.ps1
# (ASCII only on purpose: Windows PowerShell 5.1 misreads UTF-8 without BOM.)
$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$dst = Join-Path $PSScriptRoot "URROX.Desktop"
$h = @{ "User-Agent" = "URROX-setup" }

if (-not (Test-Path "$dst\libmpv-2.dll")) {
  Write-Host "Downloading mpv..."
  $rel = Invoke-RestMethod -Headers $h "https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/latest"
  $a = $rel.assets | Where-Object { $_.name -match '^mpv-dev-x86_64-\d' -and $_.name -notmatch 'v3' } | Select-Object -First 1
  if (-not $a) { throw "mpv-dev package not found in the latest release" }
  $tmp = Join-Path $env:TEMP $a.name
  Invoke-WebRequest -Headers $h $a.browser_download_url -OutFile $tmp
  $x = Join-Path $env:TEMP "mpv-dev"
  New-Item -ItemType Directory -Force $x | Out-Null
  if (Get-Command 7z -ErrorAction SilentlyContinue) { 7z x $tmp "-o$x" -y | Out-Null }
  elseif (Test-Path "$env:ProgramFiles\7-Zip\7z.exe") { & "$env:ProgramFiles\7-Zip\7z.exe" x $tmp "-o$x" -y | Out-Null }
  else { tar -xf $tmp -C $x }
  $dll = Get-ChildItem $x -Recurse -Filter "libmpv-2.dll" | Select-Object -First 1
  if (-not $dll) { throw "libmpv-2.dll not found after extracting. Install 7-Zip (winget install 7zip.7zip) and run this again." }
  Copy-Item $dll.FullName $dst
  Write-Host "Done: libmpv-2.dll"
}
Write-Host "Ready. Run:  cd URROX.Desktop;  dotnet run -c Release"
