# Run from a trusted checkout after the native fixtures and both release ZIPs
# have been built. Never use an existing installation as the destination.
[CmdletBinding()]
param(
    [string]$Previous = 'build/ArcaneLauncher-P9-windows-x64.zip',
    [string]$Release = 'build/ArcaneLauncher-P10-windows-x64.zip',
    [string]$DestinationParent = [IO.Path]::GetTempPath()
)
$ErrorActionPreference = 'Stop'
$build = (Resolve-Path -LiteralPath 'build').Path
$destination = (Resolve-Path -LiteralPath $DestinationParent).Path
if ([IO.Path]::GetPathRoot($build) -eq [IO.Path]::GetPathRoot($destination)) {
    throw 'Choose a disposable directory on a different drive.'
}
$previousZip = (Resolve-Path -LiteralPath $Previous).Path
$releaseZip = (Resolve-Path -LiteralPath $Release).Path
$folderName = 'Arcane P10 ' + [guid]::NewGuid().ToString('N')
$first = Join-Path $build $folderName
$second = Join-Path $destination $folderName
if ((Test-Path -LiteralPath $first) -or (Test-Path -LiteralPath $second)) { throw 'Test directory already exists' }
function Expand-ArcaneTestPackage([string]$Zip,[string]$Folder,[bool]$Upgrade) {
    $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $seen = @{}
        foreach ($entry in $archive.Entries) {
            $name = $entry.FullName
            if ($name -notmatch '^(data/[\w./-]+|arcane_(launcher|service)\.exe|native_assets\.json|[\w]+\.dll)$' -or
                $name.Contains('..') -or $seen.ContainsKey($name)) { throw "Unexpected package member $name" }
            $seen[$name] = $true
        }
    } finally { $archive.Dispose() }
    [IO.Compression.ZipFile]::ExtractToDirectory($Zip,$Folder,$Upgrade)
}
function Test-ArcaneWindow([string]$Folder) {
    $program = Join-Path $Folder 'arcane_launcher.exe'
    $old = @{}
    try {
        # Deliberately restrict discovery to OS tools and point HTTP clients
        # at an unavailable loopback proxy for this child process only.
        foreach ($key in 'PATH','APPDATA','HTTP_PROXY','HTTPS_PROXY','NO_PROXY') {
            $old[$key] = [Environment]::GetEnvironmentVariable($key,'Process')
        }
        $env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
        $env:APPDATA = Join-Path $Folder 'roaming'
        $env:HTTP_PROXY = 'http://127.0.0.1:1'
        $env:HTTPS_PROXY = $env:HTTP_PROXY
        $env:NO_PROXY = '127.0.0.1,localhost'
        $process = Start-Process -FilePath $program -WorkingDirectory $build -WindowStyle Hidden -PassThru
    } finally {
        foreach ($key in $old.Keys) { [Environment]::SetEnvironmentVariable($key,$old[$key],'Process') }
    }
    for ($i=0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 300
        $process.Refresh()
        if ($process.HasExited -or $process.MainWindowTitle -eq 'Arcane Launcher') { break }
    }
    if ($process.HasExited -or $process.MainWindowTitle -ne 'Arcane Launcher') { throw 'Window failed to open' }
    Start-Sleep -Milliseconds 1200
    $process.Refresh()
    if (!$process.Responding -or !$process.CloseMainWindow() -or !$process.WaitForExit(12000) -or $process.ExitCode -ne 0) {
        throw 'Window did not close cleanly'
    }
    Write-Output "Window responsive, exit 0 · $Folder"
}
Expand-ArcaneTestPackage $previousZip $first $false
[IO.File]::WriteAllText((Join-Path $first 'release-drill.marker'),'isolated-arcane-drill')
dart tool/windows_release_smoke.dart seed $first
if ($LASTEXITCODE -ne 0) { throw 'Seed failed' }
Test-ArcaneWindow $first
Copy-Item -LiteralPath $first -Destination $second -Recurse
if (!(Test-Path -LiteralPath (Join-Path $second 'release-drill.marker'))) { throw 'Missing copy' }
# Keep the original sample for inspection but make stale absolute references fail.
Rename-Item -LiteralPath $first -NewName ($folderName + ' original')
Expand-ArcaneTestPackage $releaseZip $second $true
Test-ArcaneWindow $second
dart tool/windows_release_smoke.dart interrupt $second
if ($LASTEXITCODE -ne 73) { throw 'Expected interruption was not observed' }
dart tool/windows_release_smoke.dart verify $second
if ($LASTEXITCODE -ne 0) { throw 'Migration or recovery failed' }
Test-ArcaneWindow $second
Write-Output 'Portable upgrade and local recovery drill passed.'
