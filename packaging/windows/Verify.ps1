# Run only on an empty GitHub-hosted Windows runner.
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or (Test-Path -LiteralPath "$env:ProgramFiles\Tailscale")) {
    throw 'Use a clean hosted runner with no official client.'
}
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$build = Join-Path $root 'build\windows'
$out = Join-Path $root 'build\release'
$setups = @(Get-ChildItem -LiteralPath $out -File -Filter '*-Windows-x64-Setup.exe')
if ($setups.Count -ne 1) { throw 'Expected exactly one installer.' }
$setup = $setups[0]
$folder = Join-Path $env:LOCALAPPDATA 'Programs\TailnetCN'
$app = Join-Path $folder 'TailnetCN.exe'
$link = Join-Path ([Environment]::GetFolderPath('Programs')) 'Tailnet 中文.lnk'
$remove = Join-Path $folder 'unins000.exe'
if ((Test-Path -LiteralPath $folder) -or (Test-Path -LiteralPath $link)) {
    throw 'The test requires an empty install destination.'
}

function Invoke-SilentSetup([string]$Path) {
    $process = Start-Process -FilePath $Path -ArgumentList '/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART' -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw ('Installer exit code ' + $process.ExitCode) }
}
function Confirm-PayloadFile([string]$Expected,[string]$Actual) {
    if ((Get-FileHash -LiteralPath $Actual).Hash -ne (Get-FileHash -LiteralPath $Expected).Hash) {
        throw 'Installed file differs from build output.'
    }
}

Invoke-SilentSetup $setup.FullName
try {
    $paths = @(Get-ChildItem -LiteralPath $folder -Recurse -File -Force | ForEach-Object {
        $_.FullName.Substring($folder.Length + 1)
    })
    $allow = @('TailnetCN.exe','Offline\Translate.py','LICENSE.txt','unins000.exe','unins000.dat','unins000.msg')
    if (@($paths | Where-Object { $allow -notcontains $_ }).Count) { throw 'Unexpected installer payload.' }
    Confirm-PayloadFile "$build\TailnetCN.exe" $app
    Confirm-PayloadFile "$root\windows\Translate.py" "$folder\Offline\Translate.py"
    Confirm-PayloadFile "$root\LICENSE" "$folder\LICENSE.txt"
    if (-not (Test-Path -LiteralPath $link)) { throw 'Start menu entry missing.' }
    $assembly = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($app))
    $expected = @('Main.xaml','zh-Hans.json') + @(Get-ChildItem -LiteralPath "$build\icons" -Filter 'tray-*.ico' -Name)
    if (Compare-Object -ReferenceObject $expected -DifferenceObject $assembly.GetManifestResourceNames()) {
        throw 'Unexpected assembly resources.'
    }
    $stream = $assembly.GetManifestResourceStream('zh-Hans.json')
    try {
        $glossary = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash
    } finally { $stream.Dispose() }
    if ($glossary -ne (Get-FileHash -LiteralPath "$root\shared\zh-Hans.json").Hash) { throw 'Glossary mismatch.' }
    Write-Host 'Verified per-user install, bundle contents and embedded glossary.'
    # Let the Windows shell expand the installed shortcut, then check the executable it started.
    if (Get-Process -Name TailnetCN -ErrorAction SilentlyContinue) { throw 'Unexpected running panel.' }
    Start-Process -FilePath $link
    $panel = $null
    for ($i=0; $i -lt 60; $i++) {
        $panel = Get-Process -Name TailnetCN -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($panel) { break }
        Start-Sleep -Milliseconds 250
    }
    if (-not $panel) { throw 'The Start menu shortcut did not launch the panel.' }
    try {
        if ($panel.MainModule.FileName -ne $app) { throw 'Shortcut launched an unexpected executable.' }
        [void]$panel.Handle
        if (-not $panel.WaitForInputIdle(20000)) { throw 'Window initialization timed out.' }
        for ($i=0; $i -lt 40; $i++) {
            $panel.Refresh()
            if ($panel.HasExited) { throw 'The panel exited unexpectedly.' }
            if ($panel.MainWindowHandle -ne [IntPtr]::Zero -and $panel.MainWindowTitle -eq 'Tailnet 中文') { break }
            Start-Sleep -Milliseconds 250
        }
        if ($i -eq 40) { throw 'Panel window was not found.' }
        Start-Sleep -Seconds 2
        $panel.Refresh()
        if (-not $panel.Responding -or -not $panel.CloseMainWindow() -or -not $panel.WaitForExit(12000) -or $panel.ExitCode -ne 0) {
            throw 'The panel did not close normally.'
        }
        Write-Host 'Installed Windows app opened through the Start menu shortcut and closed normally.'
    } finally {
        if (-not $panel.HasExited) { $panel.Kill(); $panel.WaitForExit() }
        $panel.Dispose()
    }
} finally {
    if (Test-Path -LiteralPath $remove) { Invoke-SilentSetup $remove }
}
if ((Test-Path -LiteralPath $app) -or (Test-Path -LiteralPath $link) -or (Test-Path -LiteralPath "$folder\Offline\Translate.py") -or (Test-Path -LiteralPath "$folder\LICENSE.txt")) {
    throw 'Uninstall left installed payload files or a shortcut.'
}
Write-Host 'Uninstall verified.'
$sum = (Get-FileHash -LiteralPath $setup.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
$entry = $sum + '  ' + $setup.Name
Write-Host $entry
[IO.File]::WriteAllText((Join-Path $out 'SHA256SUMS-windows.txt'), $entry + [char]10, [Text.Encoding]::ASCII)
