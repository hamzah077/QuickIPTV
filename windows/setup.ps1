# تجهيز التشغيل المحلي (dotnet run): ينزل محرك الفيديو mpv و yt-dlp (للتيزر) جنب المشروع.
# الاستخدام من مجلد windows:   powershell -ExecutionPolicy Bypass -File .\setup.ps1
$ErrorActionPreference = "Stop"
$dst = Join-Path $PSScriptRoot "URROX.Desktop"
$h = @{ "User-Agent" = "URROX-setup" }

if (-not (Test-Path "$dst\libmpv-2.dll")) {
  Write-Host "تنزيل mpv…"
  $rel = Invoke-RestMethod -Headers $h "https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/latest"
  $a = $rel.assets | Where-Object { $_.name -match '^mpv-dev-x86_64-\d' -and $_.name -notmatch 'v3' } | Select-Object -First 1
  $tmp = Join-Path $env:TEMP $a.name
  Invoke-WebRequest -Headers $h $a.browser_download_url -OutFile $tmp
  $x = Join-Path $env:TEMP "mpv-dev"
  if (Get-Command 7z -ErrorAction SilentlyContinue) { 7z x $tmp "-o$x" -y | Out-Null }
  elseif (Test-Path "$env:ProgramFiles\7-Zip\7z.exe") { & "$env:ProgramFiles\7-Zip\7z.exe" x $tmp "-o$x" -y | Out-Null }
  else { tar -xf $tmp -C (New-Item -ItemType Directory -Force $x) }
  Copy-Item (Get-ChildItem $x -Recurse -Filter "libmpv-2.dll" | Select-Object -First 1).FullName $dst
  Write-Host "تم: libmpv-2.dll"
}
if (-not (Test-Path "$dst\yt-dlp.exe")) {
  Write-Host "تنزيل yt-dlp…"
  Invoke-WebRequest -Headers $h "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe" -OutFile "$dst\yt-dlp.exe"
  Write-Host "تم: yt-dlp.exe"
}
Write-Host "جاهز. شغّل:  cd URROX.Desktop;  dotnet run -c Release"
