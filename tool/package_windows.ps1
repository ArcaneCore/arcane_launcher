$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath 'build/windows/x64/runner/Release').Path
$target = Join-Path (Resolve-Path -LiteralPath 'build').Path 'ArcaneLauncher-P10-windows-x64.zip'
$inputs = @((Get-Content -LiteralPath 'build/windows/x64/install_manifest.txt')) + @((Join-Path $root 'arcane_launcher.exe'), (Join-Path $root 'arcane_service.exe'))
$verified = @{}
if (Test-Path -LiteralPath $target) { throw "Archive already exists. Preserve it under a different name before packaging." }
$archive = [System.IO.Compression.ZipFile]::Open($target, [System.IO.Compression.ZipArchiveMode]::Create)
try {
  foreach ($inputPath in $inputs) {
    $file = (Resolve-Path -LiteralPath $inputPath).Path
    if (!$file.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "Unexpected path $file" }
    $name = $file.Substring($root.Length+1).Replace('\','/')
    if ($name -notmatch '^(data/(flutter_assets/|app\.so$|icudtl\.dat$)|arcane_(launcher|service)\.exe$|native_assets\.json$|[\w]+\.dll$)' -or $verified.ContainsKey($name)) { throw "Unexpected entry $name" }
    $verified[$name] = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file, $name) | Out-Null
  }
} finally { $archive.Dispose() }
foreach ($name in 'data/app.so','data/icudtl.dat','data/flutter_assets/AssetManifest.bin','flutter_windows.dll','arcane_launcher.exe','arcane_service.exe') {
  if (!$verified.ContainsKey($name)) { throw "Missing runtime file $name" }
}
$archive = [System.IO.Compression.ZipFile]::OpenRead($target)
try {
  foreach ($entry in $archive.Entries) {
    $stream = $entry.Open()
    try { $hash = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash } finally { $stream.Dispose() }
    if ($hash -ne $verified[$entry.FullName]) { throw "Hash mismatch $($entry.FullName)" }
    $verified.Remove($entry.FullName)
  }
  if ($verified.Count -ne 0) { throw "Incomplete archive" }
  "Verified $($archive.Entries.Count) files"
} finally { $archive.Dispose() }
Get-FileHash -LiteralPath $target -Algorithm SHA256 | Format-List
(Get-Item -LiteralPath $target).Length
