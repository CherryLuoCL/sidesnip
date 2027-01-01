# Builds Sidesnip.exe with the C# compiler that ships with Windows. Nothing to install.
# Use -Tests to build and run the automated tests instead.
# -Live runs the checks that need real windows (a few windows appear for some seconds).
# -Out builds the program under another name, for example while Sidesnip.exe is running.
param([switch]$Tests, [switch]$Live, [string]$Out = "$PSScriptRoot\Sidesnip.exe")
$ErrorActionPreference = 'Stop'
$fw  = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319"
$src = Join-Path $PSScriptRoot 'src'
$refs = 'System.dll','System.Core.dll','System.Drawing.dll','System.Windows.Forms.dll'
$common = @('/nologo','/unsafe','/optimize+','/platform:x64','/codepage:65001','/warn:3',"/win32manifest:$src\app.manifest") + ($refs | ForEach-Object { "/r:$_" })

if ($Tests) {
    $bin = Join-Path $PSScriptRoot 'tests\bin'
    New-Item -ItemType Directory -Force $bin | Out-Null
    & "$fw\csc.exe" @common /nowarn:1690 /target:exe /main:Sidesnip.Tests "/out:$bin\Tests.exe" "$src\*.cs" "$PSScriptRoot\tests\*.cs"
    if ($LASTEXITCODE) { throw 'Build failed' }
    $parts = 'ui','join','up' | ForEach-Object {                      # independent of each other, so at the same time
        Start-Process "$bin\Tests.exe" "`"$bin`" $_" -PassThru -NoNewWindow -RedirectStandardOutput "$bin\$_.log" }
    $parts | ForEach-Object { $null = $_.Handle; $_.WaitForExit() }
    'ui','join','up' | ForEach-Object { Get-Content "$bin\$_.log" -Encoding UTF8; Remove-Item "$bin\$_.log" }
    & "$bin\Tests.exe" $bin speed                                    # alone, because it measures time
    exit (($parts | Measure-Object ExitCode -Sum).Sum + $LASTEXITCODE)
}
if ($Live) {
    $bin = Join-Path $PSScriptRoot 'tests\bin'
    New-Item -ItemType Directory -Force $bin | Out-Null
    & "$fw\csc.exe" @common /nowarn:1690 /target:exe /main:Sidesnip.Live "/out:$bin\Live.exe" "$src\*.cs" "$PSScriptRoot\tests\*.cs" "$PSScriptRoot\tests\live\*.cs"
    if ($LASTEXITCODE) { throw 'Build failed' }
    & "$bin\Live.exe" "$PSScriptRoot\Sidesnip.exe" $bin
    exit $LASTEXITCODE
}
$ico = Join-Path $src 'app.ico'
$extra = @(); if (Test-Path $ico) { $extra += "/win32icon:$ico" }
& "$fw\csc.exe" @common @extra /target:winexe "/out:$Out" "$src\*.cs"
if ($LASTEXITCODE) { throw 'Build failed' }
Write-Host "Built $Out"
