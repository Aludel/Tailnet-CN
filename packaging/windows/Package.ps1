[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$built = Join-Path $root 'build\windows'
$exe = Join-Path $built 'TailnetCN.exe'
$version = [Reflection.AssemblyName]::GetAssemblyName($exe).Version.ToString(3)
[xml]$metadata = Get-Content -LiteralPath (Join-Path $root 'macos\Info.plist') -Raw -Encoding UTF8
$expected = $metadata.SelectSingleNode("//key[.='CFBundleShortVersionString']/following-sibling::string[1]").InnerText
if ($version -ne $expected) { throw 'Platform versions do not match.' }
$compiler = Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'
if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) { throw 'Inno Setup 6 is required.' }

# Pin the matching Simplified Chinese language file from Inno Setup 6.7.1.
$language = Join-Path $built 'ChineseSimplified.isl'
$uri = 'https://raw.githubusercontent.com/jrsoftware/issrc/cfdf48923178df4b4f040e038b423aa555a61ffc/Files/Languages/Unofficial/ChineseSimplified.isl'
Invoke-WebRequest -UseBasicParsing -Uri $uri -OutFile $language
if ((Get-FileHash -Algorithm SHA256 -LiteralPath $language).Hash -ne '7d544b9bb1d142cfa11f2e5d3cc8abe2e55f8e066c5124e3772675aa236e1278') {
    throw 'The installer translation does not match its published source.'
}
& $compiler '/Qp' "/DAppVersion=$version" (Join-Path $PSScriptRoot 'TailnetCN.iss')
if ($LASTEXITCODE -ne 0) { throw 'Installer compilation failed.' }
