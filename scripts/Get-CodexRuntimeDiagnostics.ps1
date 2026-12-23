[CmdletBinding()]
param(
    [switch]$Json,
    [switch]$SkipVersionProbe
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'This diagnostic supports Windows only.' }

$healthScript = Join-Path $PSScriptRoot 'Repair-CodexBundledPlugins.ps1'
$processCodexHome = [Environment]::GetEnvironmentVariable('CODEX_HOME', 'Process')
$healthArguments = @{ InspectOnly = $true; SkipCliInspection = $true; Json = $true }
if (-not [string]::IsNullOrWhiteSpace($processCodexHome)) {
    $healthArguments.CodexHomePath = $processCodexHome
}
$health = (& $healthScript @healthArguments | Out-String) | ConvertFrom-Json -ErrorAction Stop
if ($health.SchemaVersion -ne 1 -or $health.Mode -ne 'inspect') {
    throw 'The bundled runtime helper returned an unsupported inspection report.'
}

$package = Get-AppxPackage -Name OpenAI.Codex -ErrorAction Stop | Sort-Object Version -Descending | Select-Object -First 1
if ($null -eq $package -or $package.Version.ToString() -ne $health.Package.Version) {
    throw 'The registered Codex package changed during inspection. Run the diagnostic again.'
}

# Keep the results for each role, but probe an executable only once.
$probeResults = @{}
function Get-CliCandidate {
    param([string]$Role, [AllowNull()][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return [pscustomobject]@{ Role = $Role; Path = $null; Exists = $false; Version = $null; ProbeStatus = 'Unset' }
    }
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [IO.Path]::IsPathRooted($expanded)) {
        return [pscustomobject]@{ Role = $Role; Path = $Path; Exists = $null; Version = $null; ProbeStatus = 'RelativePath' }
    }
    try { $fullPath = [IO.Path]::GetFullPath($expanded) }
    catch { return [pscustomobject]@{ Role = $Role; Path = $Path; Exists = $null; Version = $null; ProbeStatus = 'InvalidPath' } }
    if (-not $probeResults.ContainsKey($fullPath)) {
        $exists = Test-Path -LiteralPath $fullPath -PathType Leaf
        $version = $null
        $status = if ($exists) { 'Skipped' } else { 'Missing' }
        if ($exists -and -not $SkipVersionProbe) {
            if ([IO.Path]::GetExtension($fullPath) -ine '.exe') {
                # Record npm wrappers and scripts without executing arbitrary shell code.
                $status = 'WrapperNotProbed'
            }
            else {
                $previousPreference = $ErrorActionPreference
                try {
                    $ErrorActionPreference = 'Continue'
                    $output = & $fullPath --version 2>&1
                    $exitCode = $LASTEXITCODE
                    $match = [regex]::Match(($output | Out-String), '(?m)^\s*codex(?:-cli)?\s+(?<version>\d+(?:\.\d+){2,3}(?:[-+][A-Za-z0-9.+-]+)?)\s*$')
                    if ($exitCode -eq 0 -and $match.Success) {
                        $version = $match.Groups['version'].Value
                        $status = 'Verified'
                    }
                    else { $status = 'VersionUnconfirmed' }
                }
                catch { $status = 'ProbeFailed' }
                finally { $ErrorActionPreference = $previousPreference }
            }
        }
        $probeResults[$fullPath] = @{ Exists = $exists; Version = $version; ProbeStatus = $status }
    }
    $result = $probeResults[$fullPath]
    return [pscustomobject]@{ Role = $Role; Path = $fullPath; Exists = $result.Exists; Version = $result.Version; ProbeStatus = $result.ProbeStatus }
}

$commands = @(Get-Command codex -All -ErrorAction SilentlyContinue)
$pathResolution = @(foreach ($command in $commands) {
    $commandPath = if ($command.CommandType.ToString() -in @('Application', 'ExternalScript')) { $command.Source }
    [pscustomobject]@{ CommandType = $command.CommandType.ToString(); Path = $commandPath }
})
$cliRow = @($health.Runtime.Files | Where-Object Name -eq 'codex.exe')
if ($cliRow.Count -ne 1) { throw 'The installed AppX CLI source could not be identified.' }
$cliCandidates = @(
    Get-CliCandidate -Role 'AppX runtime' -Path $cliRow[0].Source
    Get-CliCandidate -Role 'Relocated desktop runtime' -Path $cliRow[0].Destination
    Get-CliCandidate -Role 'Standalone CLI candidate' -Path (Join-Path $env:LOCALAPPDATA 'Programs\OpenAI\Codex\bin\codex.exe')
    Get-CliCandidate -Role 'Process CODEX_CLI_PATH' -Path ([Environment]::GetEnvironmentVariable('CODEX_CLI_PATH', 'Process'))
    Get-CliCandidate -Role 'User CODEX_CLI_PATH' -Path ([Environment]::GetEnvironmentVariable('CODEX_CLI_PATH', 'User'))
    foreach ($entry in $pathResolution) {
        if ($entry.Path) { Get-CliCandidate -Role 'PATH candidate' -Path $entry.Path }
    }
)

$cachePath = Join-Path $health.CodexHome.Canonical 'models_cache.json'
$cacheItem = if (Test-Path -LiteralPath $cachePath) { Get-Item -LiteralPath $cachePath -Force -ErrorAction Stop }
$cacheIsFile = $null -ne $cacheItem -and -not $cacheItem.PSIsContainer
$cacheIsReparsePoint = $null -ne $cacheItem -and [bool]($cacheItem.Attributes -band [IO.FileAttributes]::ReparsePoint)

$report = [ordered]@{
    SchemaVersion = 1
    Package = [ordered]@{
        Version = $health.Package.Version
        Status = $package.Status.ToString()
    }
    CodexHome = [ordered]@{
        ProcessEnvironment = $processCodexHome
        UserEnvironment = $health.CodexHome.UserEnvironment
        Canonical = $health.CodexHome.Canonical
        NeedsRepair = $health.CodexHome.NeedsRepair
    }
    Runtime = [ordered]@{
        RelocatedRuntimeConfigured = $health.Runtime.RelocatedRuntimeConfigured
        DriftDetected = $health.Runtime.DriftDetected
        RepairRecommended = $health.Runtime.RepairRecommended
        Files = @($health.Runtime.Files | Select-Object Name, SourceExists, DestinationExists, Matches)
    }
    PathResolution = $pathResolution
    CliCandidates = $cliCandidates
    ModelCache = [ordered]@{
        Path = $cachePath
        Exists = $null -ne $cacheItem
        IsFile = $cacheIsFile
        IsReparsePoint = $cacheIsReparsePoint
        LengthBytes = if ($cacheIsFile -and -not $cacheIsReparsePoint) { $cacheItem.Length } else { $null }
        LastWriteTimeUtc = if ($cacheIsFile -and -not $cacheIsReparsePoint) { $cacheItem.LastWriteTimeUtc.ToString('o') } else { $null }
    }
    Notes = @(
        'PATH resolution and a standalone CLI version do not establish which runtime Desktop uses.',
        'Cache metadata alone cannot establish staleness or model entitlement. Compare the actual model pickers for the same account.',
        'This diagnostic does not read model-cache contents, authentication data or chat history.'
    )
}
if ($Json) { $report | ConvertTo-Json -Depth 6; return }

Write-Output 'Codex Windows runtime and model-cache diagnostics (read-only)'
Write-Output "AppX version: $($report.Package.Version); package status: $($report.Package.Status)"
Write-Output "Canonical CODEX_HOME: $($report.CodexHome.Canonical)"
Write-Output "CODEX_HOME repair needed: $($report.CodexHome.NeedsRepair)"
Write-Output "Relocated runtime configured: $($report.Runtime.RelocatedRuntimeConfigured); drift: $($report.Runtime.DriftDetected)"
$cliCandidates | Format-Table Role, Version, ProbeStatus, Path -AutoSize
Write-Output "Model cache: $cachePath"
Write-Output "Exists: $($report.ModelCache.Exists); last write (UTC): $($report.ModelCache.LastWriteTimeUtc)"
$report.Notes | Write-Output
