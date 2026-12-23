[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [switch]$Apply,
    [ValidatePattern('^models_cache\.json\.bak\.(?:\d{14}|\d{8}-\d{6}-[a-fA-F0-9]{8})$')]
    [string]$RestoreBackupName
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'This repair supports Windows only.' }

$diagnosticScript = Join-Path $PSScriptRoot 'Get-CodexRuntimeDiagnostics.ps1'
$diagnosis = (& $diagnosticScript -SkipVersionProbe -Json | Out-String) | ConvertFrom-Json -ErrorAction Stop
if ($diagnosis.SchemaVersion -ne 1 -or $diagnosis.CodexHome.NeedsRepair) {
    throw 'Resolve the CODEX_HOME path before changing its model cache.'
}
$canonicalHome = [IO.Path]::GetFullPath($diagnosis.CodexHome.Canonical)
$cachePath = Join-Path $canonicalHome 'models_cache.json'
if ([IO.Path]::GetFullPath($diagnosis.ModelCache.Path) -ine $cachePath) {
    throw 'The model cache path does not match the canonical CODEX_HOME.'
}

function Get-RegularFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Expected a regular file at $Path. Nothing was changed at this path."
    }
    return $item
}

$restoring = -not [string]::IsNullOrWhiteSpace($RestoreBackupName)
$stamp = '{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), ([guid]::NewGuid().ToString('N').Substring(0, 8))
$backupName = if ($restoring) { $RestoreBackupName } else { "models_cache.json.bak.$stamp" }
$backupPath = Join-Path $canonicalHome $backupName
$preservedName = "models_cache.json.pre-restore.$stamp"
$preservedPath = Join-Path $canonicalHome $preservedName

function Assert-CacheInputs {
    $current = Get-RegularFile -Path $cachePath
    $backup = Get-RegularFile -Path $backupPath
    if ($restoring) {
        if ($null -eq $backup) { throw 'The requested model-cache backup is missing.' }
        if (Test-Path -LiteralPath $preservedPath) { throw 'A restore preservation file already exists.' }
    }
    else {
        if ($null -eq $current) { throw 'No existing model cache to refresh. Reopen Codex and check the model picker.' }
        if ($null -ne $backup) { throw 'The backup path already exists.' }
    }
}

if (-not $restoring -and ($diagnosis.Package.Status -ne 'Ok' -or $diagnosis.Runtime.RepairRecommended -or
        @($diagnosis.Runtime.Files | Where-Object { -not $_.SourceExists }).Count -gt 0)) {
    throw 'Verify the installed AppX package and synchronize configured runtime drift before refreshing the model cache.'
}
Assert-CacheInputs

$operation = if ($restoring) {
    "Restore the selected model-cache backup and preserve any current cache as $preservedPath"
}
else { "Rename the existing model cache to $backupPath for regeneration on next startup" }

if (-not $Apply) {
    [pscustomobject]@{
        Outcome = 'Preview'
        CachePath = $cachePath
        BackupPath = $backupPath
        Operation = $operation
    } | Format-List
    return
}
if (-not $PSCmdlet.ShouldProcess($cachePath, $operation)) { return }

$livePackage = Get-AppxPackage -Name OpenAI.Codex -ErrorAction Stop | Sort-Object Version -Descending | Select-Object -First 1
if ($null -eq $livePackage -or $livePackage.Version.ToString() -ne $diagnosis.Package.Version -or
        (-not $restoring -and $livePackage.Status.ToString() -ne 'Ok')) {
    throw 'The registered package changed or became unhealthy. Rerun diagnosis before changing the cache.'
}
$running = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
    $_.Name -in @('ChatGPT.exe', 'Codex.exe', 'codex.exe', 'node_repl.exe', 'codex-code-mode-host.exe')
})
if ($running.Count -gt 0) { throw 'Fully exit Codex Desktop and CLI processes using its cache, then run this script from standalone PowerShell.' }
Assert-CacheInputs

if (-not $restoring) {
    Rename-Item -LiteralPath $cachePath -NewName $backupName -ErrorAction Stop
    [pscustomobject]@{
        Outcome = 'BackupCreated'
        CachePath = $cachePath
        BackupPath = $backupPath
        RestoreBackupName = $backupName
    } | Format-List
    Write-Output 'Start Codex manually, allow the cache to regenerate, and verify the model picker for the same account.'
    return
}

# Preserve a regenerated cache before rollback. If restoring the backup fails,
# put the preserved cache back when the original name is still free.
$preservedCurrent = $false
try {
    if (Test-Path -LiteralPath $cachePath -PathType Leaf) {
        Rename-Item -LiteralPath $cachePath -NewName $preservedName -ErrorAction Stop
        $preservedCurrent = $true
    }
    Rename-Item -LiteralPath $backupPath -NewName 'models_cache.json' -ErrorAction Stop
}
catch {
    if ($preservedCurrent -and -not (Test-Path -LiteralPath $cachePath)) {
        Rename-Item -LiteralPath $preservedPath -NewName 'models_cache.json' -ErrorAction Stop
    }
    throw
}
[pscustomobject]@{
    Outcome = 'BackupRestored'
    CachePath = $cachePath
    PreservedCachePath = if ($preservedCurrent) { $preservedPath } else { $null }
} | Format-List
Write-Output 'Start Codex manually and verify the restored state.'
