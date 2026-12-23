# Codex Windows Bundled Plugin Repair

Codex Windows Bundled Plugin Repair 是一个用于诊断和安全修复 Windows 版 Codex Desktop 内置插件失效、运行时不同步、CLI 版本不一致和预期模型缺失问题的 Codex Skill。
Codex Windows Bundled Plugin Repair is a Codex skill for diagnosing and safely repairing bundled-plugin failures, runtime drift, CLI version discrepancies, and missing expected models in Codex Desktop for Windows.

[中文](README.md)

Current version: `v0.4.0`. The former [codex-desktop-runtime-repair](https://github.com/myskillstore/codex-desktop-runtime-repair) project has migrated here, including its model-availability and local-cache recovery workflow.

## Why this exists

After a Codex Desktop update, runtime relocation, or a junctioned Codex data directory, bundled tools such as Browser, Chrome, and Computer Use can disappear from both the UI and new task capability catalogs. Another easily misclassified case is a browser page that is visibly open while the current task cannot enumerate or control its tab: creation may have succeeded even though the automation handle was never returned or has gone stale. Restarting, opening duplicate tabs, or repeatedly reinstalling one plugin may not address the root cause and can make diagnosis noisier or broaden a reserved-marketplace failure.

This skill turns the repair into an evidence-driven sequence: first distinguish page rendering from automation control and try to enumerate and reattach the existing tab; only then compare lexical and canonical Codex data paths, validate the reserved marketplace, compare the current AppX bundle with relocated runtime hashes, and apply the smallest supported mutation. It does not take ownership of `WindowsApps`, reset the whole `.codex` directory, or create multi-gigabyte plugin-cache backups by default.

It also diagnoses missing expected models. Standalone CLI, Desktop, and runtime overrides can point to different executables. Compare actual versions, all six runtime hashes and model pickers for the same account before considering a local cache refresh. If evidence supports it, back up only the cache file and retain a rollback path.

Use it when:

- several bundled plugins disappear together, including Browser, Chrome, Computer Use, Sites, or Visualize;
- logs say that `openai-bundled` is reserved and cannot be added from the submitted source;
- plugins are enabled but Browser or Computer Use cannot initialize;
- a browser page is visible but the current task cannot read its DOM, capture it, or interact with it;
- local `codex.exe`, `node_repl.exe`, or helper binaries remain stale after an update;
- an expected model is absent in Desktop, or the standalone CLI and Desktop versions or runtime paths differ;
- commands execute but their results fail with a code-mode IPC decode error such as a missing `code_mode_host_duration_ns` field;
- `%USERPROFILE%\.codex` is a junction to another volume.

It is not intended for ordinary third-party plugin installation, non-Windows systems, or general website failures.

## Capabilities

- Read-only inspection by default.
- Distinguishes a visible page from an attached automation handle and recovers existing tabs first.
- Detects lexical/canonical `CODEX_HOME` mismatches.
- Checks the `openai-bundled` configured and materialized paths.
- Compares SHA-256 hashes for the current AppX and relocated runtime.
- Includes `codex-code-mode-host.exe`, which may not expose useful Windows file-version metadata.
- Can persist the correct canonical `CODEX_HOME`.
- Can repair only the bundled-marketplace section in `config.toml`.
- Backs up and replaces only runtime files that have drifted.
- Compares AppX, standalone CLI, PATH and existing runtime overrides and reports model-cache metadata.
- Supports a separate preview, backup and rollback of the model cache without manipulating model entitlement.
- Avoids pointing a modern reserved marketplace at an `openai-bundled-fixed` copy.
- Reports compact diagnostic facts without dumping private configuration.

## Installation

Clone the repository into the Codex Skills directory:

```powershell
git clone <repository-url> "$env:CODEX_HOME\skills\codex-windows-bundled-plugin-repair"
```

If `CODEX_HOME` is not set:

```powershell
git clone <repository-url> "$env:USERPROFILE\.codex\skills\codex-windows-bundled-plugin-repair"
```

Reopen Codex, then describe the failure naturally or invoke the skill explicitly:

```text
$codex-windows-bundled-plugin-repair
```

## Usage

Start with read-only inspection:

```powershell
powershell -ExecutionPolicy Bypass -File "<skill-dir>\scripts\Repair-CodexBundledPlugins.ps1" -InspectOnly
```

For structured output:

```powershell
powershell -ExecutionPolicy Bypass -File "<skill-dir>\scripts\Repair-CodexBundledPlugins.ps1" -InspectOnly -Json
```

Choose the narrowest repair supported by the findings:

```powershell
# Fix a junction/canonical-path mismatch
powershell -ExecutionPolicy Bypass -File "<skill-dir>\scripts\Repair-CodexBundledPlugins.ps1" -RepairCodexHome

# Repair a stale openai-bundled config source
powershell -ExecutionPolicy Bypass -File "<skill-dir>\scripts\Repair-CodexBundledPlugins.ps1" -RepairMarketplaceSource

# Fully exit Codex first, then repair runtime drift
powershell -ExecutionPolicy Bypass -File "<skill-dir>\scripts\Repair-CodexBundledPlugins.ps1" -RepairRuntimeDrift
```

When a page is visible but uncontrollable, start with [Browser Control Handle Recovery](references/browser-control-recovery.md). See [Diagnosis and Repair Method](references/diagnosis-and-repair.md) for the full installation decision process and stopping condition.

## Missing models and runtime versions

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-CodexRuntimeDiagnostics.ps1 -Json
```

Resolve configured runtime drift using the existing six-file synchronization workflow first. If runtime checks pass, the model is available to the same account in another current client and evidence points to a local cache problem, preview the cache operation, then save work and fully exit Codex before applying:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Refresh-CodexModelCache.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Refresh-CodexModelCache.ps1 -Apply
```

The script renames only the existing `models_cache.json` to a dated backup. Retain the returned `RestoreBackupName` and verify the model picker after opening the app. See [Runtime and model-cache recovery](references/runtime-and-model-recovery.md) for diagnosis, CLI updates, backup and rollback commands.

## Static pre-start inspection

`-InspectOnly -SkipCliInspection -Json` continues to check paths, manifests and runtime hashes without starting CLI or Desktop. The update skill can orchestrate authorized six-file synchronization after registration. Model-cache refresh is a separate manual action and is excluded from `-RepairAll` and the update workflow.

## Safety boundaries

- Inspect first and obtain authorization for the specific mutation.
- Never modify `WindowsApps` ACLs or ownership.
- Never delete the whole Codex data directory.
- Never stop Codex automatically.
- Never print complete config, logs, task history, or authentication data.
- Back up only files and environment values that will be changed.

## Validation

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "scripts\Test-CodexBundledPluginRepair.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File "scripts\Test-CodexModelRecovery.ps1"
conda run -n codex-base python "<skill-creator>\scripts\quick_validate.py" .
conda run -n codex-base python "<open-source-skill-publisher>\scripts\scan_release_safety.py" .
```

If the CLI plugin-list query cannot complete, add `-StaticOnly` to the first test to verify static paths, hashes and the read-only contract. Actual plugin listing remains unverified in this mode.

## License

[MIT](LICENSE)
