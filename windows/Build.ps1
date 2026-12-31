[CmdletBinding()]
param([switch]$Gallery)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$base = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$csc = Join-Path $base 'csc.exe'
$out = Join-Path $root 'build\windows'
$icons = Join-Path $out 'icons'
New-Item -ItemType Directory -Force -Path $out | Out-Null
$program = if ($Gallery) { 'Gallery.exe' } else { 'TailnetCN.exe' }
$binary = Join-Path $out $program
if (Test-Path -LiteralPath $binary) { throw "Move the previous build out of $out and try again." }
if (-not (Test-Path -LiteralPath $csc)) { throw 'Install .NET Framework 4.8 x64.' }

& python (Join-Path $root 'tools\artwork.py') windows $icons
if ($LASTEXITCODE -ne 0) { throw 'Icon generation failed. Python 3.9+ is required.' }
$flags = @('/nologo','/platform:x64','/codepage:65001','/optimize+',
    '/r:System.Security.dll','/r:System.Net.Http.dll','/r:System.Web.Extensions.dll',
    '/r:System.Drawing.dll','/r:System.Windows.Forms.dll','/r:System.Xaml.dll',
    "/r:$base\WPF\WindowsBase.dll","/r:$base\WPF\PresentationFramework.dll",
    "/r:$base\WPF\PresentationCore.dll","/resource:$root\shared\zh-Hans.json,zh-Hans.json",
    "/resource:$PSScriptRoot\Main.xaml,Main.xaml","/win32manifest:$PSScriptRoot\Panel.manifest",
    "/win32icon:$icons\TailnetCN.ico","/out:$binary")
foreach ($icon in (Get-ChildItem -LiteralPath $icons -Filter 'tray-*.ico' -File)) {
    $flags += "/resource:$($icon.FullName),$($icon.Name)"
}
$sources = foreach ($file in 'Core','Panel','Local','UI','Portrait','Finish','Batch','Taildrop','DropTarget','Review') {
    Join-Path $PSScriptRoot "$file.cs"
}
if ($Gallery) {
    $flags += @('/target:exe','/define:GALLERY','/main:TailnetCN.Gallery')
    $sources += (Join-Path $root 'tools\gallery\Gallery.cs')
} else {
    $flags += '/target:winexe'
}
& $csc @flags @sources
if ($LASTEXITCODE -ne 0) { throw 'Build failed.' }

if ($Gallery) {
    $images = Join-Path $root 'build\gallery'
    & $binary (Join-Path $root 'build\demo\windows.json') $images
    if ($LASTEXITCODE -ne 0) { throw "Rendering failed ($LASTEXITCODE)." }
} else {
    $offline = Join-Path $out 'Offline'
    New-Item -ItemType Directory -Force -Path $offline | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Translate.py') -Destination $offline
    Write-Host "Built $binary"
}
