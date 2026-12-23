# Windows Codex runtime and model-cache recovery

This workflow replaces the former [Codex Windows Runtime Repair](https://github.com/myskillstore/codex-desktop-runtime-repair). Use it when Desktop and CLI versions disagree, an expected model is absent from the Desktop picker, or the local runtime/cache may be stale.

## 1. Diagnose the installed runtime and model availability

Run a read-only report:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-CodexRuntimeDiagnostics.ps1 -Json
```

The report compares the registered AppX package and all six runtime files using the existing static bundled-plugin inspection. It lists the PATH resolution, standalone CLI candidate, bundled AppX CLI, relocated runtime, and configured process/user `CODEX_CLI_PATH` values. Executable candidates are probed with `--version`; a wrapper, missing file, or failed probe has an unknown version. Add `-SkipVersionProbe` to perform the report without launching any CLI. The existing `Repair-CodexBundledPlugins.ps1 -InspectOnly -SkipCliInspection -Json` contract is unchanged.

The model-cache section reports the canonical `CODEX_HOME\models_cache.json` path, existence, file type, size and modification time. It does not read or display the cache body. A timestamp is evidence of when a file changed, not proof of stale model availability.

Check the expected model in the actual CLI model picker and in the Desktop model picker using the same account and workspace. Consult current [official Codex CLI documentation](https://learn.chatgpt.com/docs/codex/cli) for installation and updates. A particular historical CLI version is not a current model-access baseline. If the standalone CLI is demonstrably outdated, the user may update that installation with its own supported `codex update` command or the official installation method originally used. Confirm which executable is selected before any CLI update; an updated standalone binary does not update Desktop.

| Observed evidence | Next action |
| --- | --- |
| Newer Desktop package but configured relocated runtime files differ | Fully exit Desktop and use the established `-RepairRuntimeDrift` workflow. For a post-update pre-start check, use the sibling update skill's verified synchronization script. |
| Desktop and standalone CLI versions are different | Determine which executable each client uses. Different release channels can have different versions. Do not infer a local fault from version numbers alone. |
| Runtime is current, same account sees the model in another current client, Desktop still lacks it | Check for a genuine local cache problem, after reopening Desktop and checking a fresh task. |
| Model is absent even in a current CLI and other official clients, or account/workspace availability is unclear | Investigate rollout, account, and organization policy. No local cache repair can grant access. |

## 2. Repair runtime drift using the supported bundle

Read [diagnosis-and-repair.md](diagnosis-and-repair.md). If the report shows configured relocated-runtime drift, preserve the user's work, obtain authorization, and fully exit Codex. Use the existing bundled-plugin repair:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Repair-CodexBundledPlugins.ps1 -RepairRuntimeDrift -SkipCliInspection
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Repair-CodexBundledPlugins.ps1 -InspectOnly -SkipCliInspection -Json
```

Verify the package is healthy, all six configured destination hashes match and Codex remains closed, then reopen manually. The update skill provides a complete pre-start gate for registered updates. If relocated runtime copies are unused, do not enable them just because they differ from the AppX package. Do not rename the entire `%LOCALAPPDATA%\OpenAI\Codex` root: it may contain executables named by runtime overrides and other state. Do not modify authentication files, chat history or access policies.

## 3. Refresh one local model-cache file only when justified

Use this step only if the expected model is available to the same account in another current client, runtime checks are healthy, and evidence supports a local cache issue. Save the repair and rollback commands outside Codex before closing it. Preview the exact canonical cache path:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Refresh-CodexModelCache.ps1
```

After reviewing the path and authorizing the operation, the user fully exits Desktop and CLI processes sharing the cache and runs from standalone PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Refresh-CodexModelCache.ps1 -Apply
```

The script verifies the package/runtime and data path, refuses live Codex processes or a cache that is missing, a directory or a reparse point, and renames only the existing `models_cache.json` to a unique dated backup in that same directory. No cache is created or changed during preview. Record the returned `RestoreBackupName` and `BackupPath`. Start Codex manually, allow regeneration, and verify the expected model in the actual picker. A successful rename is not by itself a successful model recovery.

If the issue remains or the regenerated cache is unusable, fully exit Codex and preview rollback using the exact backup name from the earlier output:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Refresh-CodexModelCache.ps1 -RestoreBackupName '<backup-name>'
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Refresh-CodexModelCache.ps1 -RestoreBackupName '<backup-name>' -Apply
```

Rollback preserves any regenerated cache under a unique `pre-restore` filename, then restores the selected backup. The backup must be a regular file with the expected basename inside the canonical home; legacy timestamped backup names are accepted. If the restore rename fails, the script attempts to put the preserved cache back. Preserve the error and both files if recovery cannot finish.

Cache refresh is always a separate, user-authorized action. It is not part of `-RepairAll`, a standard plugin repair, or the automatic post-update gate. Stop if the cache is absent, the path is ambiguous, the runtime cannot be verified, or account availability remains uncertain. Do not repeatedly refresh the cache or edit the model list to bypass service restrictions.
