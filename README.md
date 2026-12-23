# Codex Windows Bundled Plugin Repair

Codex Windows Bundled Plugin Repair 是一个用于诊断和安全修复 Windows 版 Codex Desktop 内置插件失效、运行时不同步、CLI 版本不一致和预期模型缺失问题的 Codex Skill。
Codex Windows Bundled Plugin Repair is a Codex skill for diagnosing and safely repairing bundled-plugin failures, runtime drift, CLI version discrepancies, and missing expected models in Codex Desktop for Windows.

[English](README.en.md)

当前版本：`v0.4.0`。已整合原 [codex-desktop-runtime-repair](https://github.com/myskillstore/codex-desktop-runtime-repair) 项目，原 Skill 的模型缺失排查和模型缓存恢复流程迁移到本仓库。

## 为什么需要它

Windows 版 Codex Desktop 更新、运行时文件迁移或 Codex 数据目录使用 junction 后，Browser、Chrome、Computer Use 等 `openai-bundled` 插件可能同时从界面和新任务的能力列表中消失。另一种容易误判的情况是浏览器页面明明已经显示，但当前任务无法枚举或控制标签页：页面创建可能成功了，只是自动化句柄没有返回或已经失效。简单重启、重复开页或反复安装单个插件不仅不一定解决问题，还可能制造重复标签页或因错误注册保留市场而扩大故障。

本 Skill 把处理过程改成可验证的顺序：先区分页面渲染状态与自动化控制状态，优先枚举并重新附着已有标签页；仍失败时再比较 Codex 数据目录的表面路径与真实路径，核对保留市场、当前 AppX 包和本地运行时哈希，最后只执行有证据支持的最小修复。它不会接管 `WindowsApps`、重置整个 `.codex` 目录，或默认备份数 GB 的完整插件缓存。

新版同时支持模型菜单缺失的排查。独立 CLI、桌面端和配置中的运行时可能分别指向不同的程序。先检查实际版本和六个运行时哈希，再比较同一账号下的模型列表。只有证据指向本地模型缓存时，才备份并刷新单个缓存文件，保留回滚入口。

适合以下情况：

- Browser、Chrome、Computer Use、Sites、Visualize 等内置插件同时消失；
- 日志出现 `openai-bundled` 为保留市场、无法从当前来源添加；
- 插件显示已启用，但 Browser 或 Computer Use 初始化失败；
- 浏览器页面已显示，但当前任务无法读取 DOM、截图或执行交互；
- Codex 更新后，本地 `codex.exe`、`node_repl.exe` 或辅助程序仍是旧版本；
- Desktop 模型菜单缺少预期模型，或独立 CLI 与 Desktop 的版本、运行时路径不一致；
- 命令已经执行，但结果返回时出现 code-mode IPC 解码错误，例如缺少 `code_mode_host_duration_ns` 字段；
- `%USERPROFILE%\.codex` 是指向其他磁盘的 junction。

不适合普通第三方插件安装、非 Windows 系统或单纯的网页故障。

## 核心能力

- 默认只读检查，不直接修改系统；
- 区分“页面已经打开”和“控制句柄已经附着”，优先恢复现有标签页；
- 识别 lexical/canonical `CODEX_HOME` 不一致；
- 检查 `openai-bundled` 配置源和物化目录；
- 比较当前 AppX 与迁移后运行时的 SHA-256；
- 覆盖可能缺少 Windows 文件版本信息的 `codex-code-mode-host.exe`；
- 按需持久化正确的 `CODEX_HOME`；
- 只修复 `config.toml` 中的内置市场段落；
- 只备份、替换发生漂移的运行时文件；
- 比较 AppX、独立 CLI、PATH 和已有运行时覆盖配置，检查模型缓存文件元数据；
- 独立预演、备份及回滚模型缓存文件；不会通过修改缓存开通模型权限；
- 避免把新版保留市场错误指向 `openai-bundled-fixed`；
- 输出适合后续验证的精简诊断结果，不转储隐私配置。

## 安装

将仓库克隆到 Codex Skills 目录：

```powershell
git clone <repository-url> "$env:CODEX_HOME\skills\codex-windows-bundled-plugin-repair"
```

如果没有设置 `CODEX_HOME`，使用：

```powershell
git clone <repository-url> "$env:USERPROFILE\.codex\skills\codex-windows-bundled-plugin-repair"
```

重新打开 Codex 后，可以自然描述故障，或显式调用：

```text
$codex-windows-bundled-plugin-repair
```

## 使用

首先运行只读检查：

```powershell
powershell -ExecutionPolicy Bypass -File "<skill-dir>\scripts\Repair-CodexBundledPlugins.ps1" -InspectOnly
```

结构化输出：

```powershell
powershell -ExecutionPolicy Bypass -File "<skill-dir>\scripts\Repair-CodexBundledPlugins.ps1" -InspectOnly -Json
```

根据检查结果选择最小修复：

```powershell
# 修复 junction/真实路径不一致
powershell -ExecutionPolicy Bypass -File "<skill-dir>\scripts\Repair-CodexBundledPlugins.ps1" -RepairCodexHome

# 修复旧的 openai-bundled 配置源
powershell -ExecutionPolicy Bypass -File "<skill-dir>\scripts\Repair-CodexBundledPlugins.ps1" -RepairMarketplaceSource

# Codex 完全退出后，修复运行时漂移
powershell -ExecutionPolicy Bypass -File "<skill-dir>\scripts\Repair-CodexBundledPlugins.ps1" -RepairRuntimeDrift
```

页面可见但无法控制时，先使用[浏览器控制句柄恢复方法](references/browser-control-recovery.md)。完整安装诊断、修复方法与停止条件见[诊断和修复方法](references/diagnosis-and-repair.md)。

## 模型缺失与运行时版本检查

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Get-CodexRuntimeDiagnostics.ps1 -Json
```

如果运行时不同步，优先使用已有的六文件同步流程。如果运行时健康、同一账号在其他当前客户端可用该模型，且证据表明本地缓存异常，先预演，再由用户保存工作并完全关闭 Codex 后执行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Refresh-CodexModelCache.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\Refresh-CodexModelCache.ps1 -Apply
```

脚本只将现有 `models_cache.json` 重命名为带时间戳的备份。保留返回的 `RestoreBackupName`，重新打开后验证模型菜单。完整诊断条件、CLI 更新、单文件备份和回滚命令见[运行时与模型缓存恢复](references/runtime-and-model-recovery.md)。

## 启动前静态检查

`-InspectOnly -SkipCliInspection -Json` 继续只检查路径、manifest 和运行时哈希，不启动 CLI 或 Desktop。更新 Skill 可在新版注册后编排已授权的六文件同步。模型缓存刷新是单独的手动操作，不属于 `-RepairAll` 或更新脚本的自动流程。

## 安全边界

- 修复前必须先检查，并获得用户对具体修改的授权；
- 不修改 `WindowsApps` ACL 或所有权；
- 不删除整个 Codex 数据目录；
- 不自动关闭 Codex；
- 不输出完整配置、日志、任务记录或认证信息；
- 备份仅包含即将被修改的文件和环境变量值。

## 验证

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "scripts\Test-CodexBundledPluginRepair.ps1"
powershell -NoProfile -ExecutionPolicy Bypass -File "scripts\Test-CodexModelRecovery.ps1"
conda run -n codex-base python "<skill-creator>\scripts\quick_validate.py" .
conda run -n codex-base python "<open-source-skill-publisher>\scripts\scan_release_safety.py" .
```

如果 CLI 的插件列表查询因网络等原因无法完成，可为第一个测试添加 `-StaticOnly`，验证静态路径、哈希和无修改检查。此模式不验证实际插件列表。

## 许可

[MIT](LICENSE)
