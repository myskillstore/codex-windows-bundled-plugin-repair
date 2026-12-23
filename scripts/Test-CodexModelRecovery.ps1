[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# All cache mutations in this test are confined to a disposable fixture.
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixture = Join-Path $tempRoot ('codex-model-recovery-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fixture -ErrorAction Stop | Out-Null
$fixture = (Resolve-Path -LiteralPath $fixture).Path
$global:modelRecoveryTest = @{
    Home = Join-Path $fixture 'data'
    Running = $false
    Drift = $false
    HomeNeedsRepair = $false
    FailRestore = $false
    PackageCalls = 0
    ChangePackage = $false
}

function Get-AppxPackage {
    $global:modelRecoveryTest.PackageCalls++
    $version = if ($global:modelRecoveryTest.ChangePackage -and $global:modelRecoveryTest.PackageCalls -gt 1) { '2.0.0.0' } else { '1.2.3.0' }
    [pscustomobject]@{ Name = 'OpenAI.Codex'; Version = [version]$version; Status = 'Ok' }
}
function Get-CimInstance {
    if ($global:modelRecoveryTest.Running) { [pscustomobject]@{ Name = 'ChatGPT.exe' } }
}
function Get-Command {
    [pscustomobject]@{ CommandType = 'Application'; Source = (Join-Path $fixture 'codex.exe') }
    [pscustomobject]@{ CommandType = 'ExternalScript'; Source = (Join-Path $fixture 'codex.ps1') }
}
function Rename-Item {
    param([string]$LiteralPath, [string]$NewName, $ErrorAction)

    if ((Split-Path -Parent ([IO.Path]::GetFullPath($LiteralPath))) -ine $global:modelRecoveryTest.Home) {
        throw 'Test attempted to rename outside the isolated cache directory.'
    }
    if ($global:modelRecoveryTest.FailRestore -and (Split-Path -Leaf $LiteralPath) -like 'models_cache.json.bak.*' -and
            $NewName -eq 'models_cache.json') {
        throw 'Mock restore rename failure.'
    }
    Microsoft.PowerShell.Management\Rename-Item -LiteralPath $LiteralPath -NewName $NewName -ErrorAction $ErrorAction
}
function Assert-Failure {
    param([string]$Case, [scriptblock]$Action, [string]$Message)
    $failure = $null
    try { & $Action | Out-Null } catch { $failure = $_.Exception.Message }
    if (-not $failure -or $failure -notmatch $Message) { throw "Expected failure for $($Case): $failure" }
}

try {
    New-Item -ItemType Directory -Path $global:modelRecoveryTest.Home | Out-Null
    foreach ($name in @('Get-CodexRuntimeDiagnostics.ps1', 'Refresh-CodexModelCache.ps1')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $fixture $name)
    }
    @'
param([switch]$InspectOnly, [switch]$SkipCliInspection, [switch]$Json, [string]$CodexHomePath)
if (-not ($InspectOnly -and $SkipCliInspection -and $Json)) { throw 'Expected static inspection only.' }
$state = $global:modelRecoveryTest
$files = foreach ($name in @('codex.exe', 'codex-code-mode-host.exe', 'node.exe', 'node_repl.exe', 'codex-command-runner.exe', 'codex-windows-sandbox-setup.exe')) {
    [pscustomobject]@{
        Name = $name; SourceExists = $true; DestinationExists = $true; Matches = -not $state.Drift
        Source = Join-Path $PSScriptRoot $name
        Destination = Join-Path (Join-Path $PSScriptRoot 'relocated') $name
    }
}
[pscustomobject]@{
    SchemaVersion = 1; Mode = 'inspect'
    Package = @{ Version = '1.2.3.0' }
    CodexHome = @{ Canonical = $state.Home; UserEnvironment = $state.Home; NeedsRepair = $state.HomeNeedsRepair }
    Runtime = @{ RelocatedRuntimeConfigured = $true; DriftDetected = $state.Drift; RepairRecommended = $state.Drift; Files = @($files) }
} | ConvertTo-Json -Depth 6
'@ | Set-Content -LiteralPath (Join-Path $fixture 'Repair-CodexBundledPlugins.ps1') -Encoding UTF8
    $diagnostic = Join-Path $fixture 'Get-CodexRuntimeDiagnostics.ps1'
    $refresh = Join-Path $fixture 'Refresh-CodexModelCache.ps1'
    $cache = Join-Path $global:modelRecoveryTest.Home 'models_cache.json'
    $sentinel = Join-Path $global:modelRecoveryTest.Home 'config.toml'
    Set-Content -LiteralPath (Join-Path $fixture 'codex.exe') -Value 'fixture, never execute' -Encoding UTF8
    Set-Content -LiteralPath $sentinel -Value 'fixture configuration' -Encoding UTF8
    Set-Content -LiteralPath $cache -Value '{"models":[]}' -Encoding UTF8
    $originalHash = (Get-FileHash -LiteralPath $cache).Hash
    $sentinelHash = (Get-FileHash -LiteralPath $sentinel).Hash

    $report = (& $diagnostic -SkipVersionProbe -Json | Out-String) | ConvertFrom-Json
    if ($report.Package.Version -ne '1.2.3.0' -or $report.ModelCache.Path -ne $cache -or
        -not $report.ModelCache.IsFile -or $report.Runtime.Files.Count -ne 6 -or
        @($report.PathResolution).Count -ne 2 -or @($report.CliCandidates | Where-Object ProbeStatus -eq 'Verified').Count) {
        throw 'Read-only diagnostic did not report the expected paths, cache metadata, and static runtime state.'
    }
    $null = & $refresh
    $null = & $refresh -Apply -WhatIf
    if ((Get-FileHash -LiteralPath $cache).Hash -ne $originalHash -or @(Get-ChildItem -LiteralPath $global:modelRecoveryTest.Home -Filter 'models_cache.json.bak.*').Count) {
        throw 'Preview or WhatIf changed the cache.'
    }

    $global:modelRecoveryTest.Running = $true
    Assert-Failure 'running Codex' { & $refresh -Apply -Confirm:$false } 'Fully exit Codex'
    $global:modelRecoveryTest.Running = $false
    $global:modelRecoveryTest.Drift = $true
    Assert-Failure 'runtime drift' { & $refresh -Apply -Confirm:$false } 'synchronize configured runtime drift'
    $global:modelRecoveryTest.Drift = $false
    $global:modelRecoveryTest.HomeNeedsRepair = $true
    Assert-Failure 'home mismatch' { & $refresh -Apply -Confirm:$false } 'Resolve the CODEX_HOME'
    $global:modelRecoveryTest.HomeNeedsRepair = $false
    $global:modelRecoveryTest.PackageCalls = 0
    $global:modelRecoveryTest.ChangePackage = $true
    Assert-Failure 'registered package changed' { & $refresh -Apply -Confirm:$false } 'registered package changed'
    $global:modelRecoveryTest.ChangePackage = $false
    Assert-Failure 'invalid backup name' { & $refresh -Apply -RestoreBackupName '..\config.toml' -Confirm:$false } 'RestoreBackupName'
    Assert-Failure 'missing backup' { & $refresh -Apply -RestoreBackupName 'models_cache.json.bak.20000101000000' -Confirm:$false } 'backup is missing'
    if ((Get-FileHash -LiteralPath $cache).Hash -ne $originalHash) { throw 'A refused operation changed the cache.' }

    $null = & $refresh -Apply -Confirm:$false
    $backups = @(Get-ChildItem -LiteralPath $global:modelRecoveryTest.Home -File -Filter 'models_cache.json.bak.*')
    if ((Test-Path -LiteralPath $cache) -or $backups.Count -ne 1 -or (Get-FileHash -LiteralPath $backups[0].FullName).Hash -ne $originalHash) {
        throw 'Cache refresh failed to preserve the original file.'
    }
    $missing = (& $diagnostic -SkipVersionProbe -Json | Out-String) | ConvertFrom-Json
    if ($missing.ModelCache.Exists) { throw 'Missing cache was not reported.' }
    Assert-Failure 'cache already missing' { & $refresh -Apply -Confirm:$false } 'No existing model cache'
    Set-Content -LiteralPath $cache -Value '{"models":["new"]}' -Encoding UTF8
    $newHash = (Get-FileHash -LiteralPath $cache).Hash
    $global:modelRecoveryTest.FailRestore = $true
    Assert-Failure 'restore rename failure' { & $refresh -Apply -RestoreBackupName $backups[0].Name -Confirm:$false } 'Mock restore rename failure'
    $global:modelRecoveryTest.FailRestore = $false
    if ((Get-FileHash -LiteralPath $cache).Hash -ne $newHash -or (Get-FileHash -LiteralPath $backups[0].FullName).Hash -ne $originalHash) {
        throw 'A failed rollback lost the preserved cache or original backup.'
    }
    $null = & $refresh -Apply -RestoreBackupName $backups[0].Name -Confirm:$false
    $preserved = @(Get-ChildItem -LiteralPath $global:modelRecoveryTest.Home -File -Filter 'models_cache.json.pre-restore.*')
    if ((Get-FileHash -LiteralPath $cache).Hash -ne $originalHash -or $preserved.Count -ne 1 -or
        (Get-FileHash -LiteralPath $preserved[0].FullName).Hash -ne $newHash) {
        throw 'Rollback failed to restore the backup and preserve the regenerated cache.'
    }
    $null = & $refresh -Apply -Confirm:$false
    $backups = @(Get-ChildItem -LiteralPath $global:modelRecoveryTest.Home -File -Filter 'models_cache.json.bak.*')
    New-Item -ItemType Directory -Path $cache | Out-Null
    Assert-Failure 'directory in place of cache' { & $refresh -Apply -RestoreBackupName $backups[0].Name -Confirm:$false } 'Expected a regular file'
    if ((Get-FileHash -LiteralPath $sentinel).Hash -ne $sentinelHash) { throw 'Unrelated configuration was modified.' }
    Write-Output 'PASS: model recovery diagnostics, preview, runtime/path/process guards, cache backup, rollback, and unrelated-file preservation.'
}
finally {
    $global:modelRecoveryTest = $null
    # Resolve the disposable fixture and verify its exact parent before recursive cleanup.
    $resolvedFixture = (Resolve-Path -LiteralPath $fixture -ErrorAction Stop).Path
    $resolvedTemp = (Resolve-Path -LiteralPath $tempRoot -ErrorAction Stop).Path.TrimEnd('\')
    if ((Split-Path -Parent $resolvedFixture) -ine $resolvedTemp -or
        (Split-Path -Leaf $resolvedFixture) -notmatch '^codex-model-recovery-test-[a-f0-9]{32}$') {
        throw 'Unexpected fixture cleanup path.'
    }
    Remove-Item -LiteralPath $resolvedFixture -Recurse -Force
}
