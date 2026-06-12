# claude-resume-scheduler

> 定时唤醒 [Claude Code](https://claude.com/claude-code)：到点自动启动、恢复你之前选中的某个会话（在它原始的工作目录里），并自动把一条预设指令发给它——这样你睡觉或出门时，Claude Code 也能继续干活。
>
> 专为 **Windows** 打造（纯 PowerShell，零依赖）。

[English docs → README.md](README.md)

![platform](https://img.shields.io/badge/platform-Windows-blue)
![shell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE)
![license](https://img.shields.io/badge/license-Apache--2.0-green)

---

## 为什么要做这个

Claude Code 的用量受 **固定时间窗的 rate limit** 限制。如果你白天把额度用满了，然后合上电脑去睡觉（或者出门），Claude Code 就一直闲到下次重置为止——这相当于浪费了你已经付费的算力。

在 Linux/macOS 上你会用 `cron` 或 `at` 解决，但 Windows 上做这件事一直很别扭。这个脚本就是 Windows 上的轻量方案：**选一个历史会话、设一个时间、然后走人。** 到点（比如刚好在额度重置之后），它会重新启动 `claude`，恢复你选中的那个会话——而且是在它原来运行的目录里——再把你留下的指令敲进去。

一句话：别在被 rate limit 之后，让 Claude Code 整晚闲着。

## 工作原理

1. 扫描 `~/.claude/projects` 下所有 Claude Code 会话日志（`*.jsonl`）。
2. 从每个日志的内容里解析出 **真实的 session UUID** 和 **原始工作目录（`cwd`）**。它刻意从不把 `agent-xxxx` 之类的 id 当成 session id。
3. 让你选一个会话——可以从列表里交互选择，也可以自动选（最新 / 按 id / 按项目目录）。
4. 等待到你设定的目标时间（期间会周期性打印倒计时）。
5. `cd` 进入该会话的原始目录，运行 `claude --resume <UUID>`。
6. Claude Code 的 TUI 界面起来之后，一个后台小进程会把你的 `-Message` 粘贴进输入框，并按回车（延迟后连按两次）以确保提交成功。

## 环境要求

- **Windows**，自带的 Windows PowerShell 5.1 或 PowerShell 7+。
- 已安装 **Claude Code**，且 `claude` 命令在 `PATH` 中可用。
- 至少有一个历史会话（即 `~/.claude/projects` 下存在 `*.jsonl` 文件）。

## 快速开始

```powershell
# 在脚本所在目录执行：
.\claude-resume-session-picker.ps1
```

这会列出你最近可恢复的会话，让你选一个，然后立即恢复。

如果要 **预约** 恢复时间并在到点时 **自动发送指令**：

```powershell
# 今晚 03:30 恢复所选会话，并让它继续干活。
.\claude-resume-session-picker.ps1 -At "03:30" -Message "继续我们之前讨论的重构。做完后跑一下测试。"
```

> **提示：** 如果 PowerShell 阻止脚本运行，给当前用户放开一次本地脚本执行权限即可：
> ```powershell
> Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
> ```

## 参数说明

| 参数 | 默认值 | 说明 |
|---|---|---|
| `-Message` | `""` | 恢复后自动粘贴进 Claude Code 并提交的文本。留空则只恢复、不发消息。 |
| `-At` / `-ResetTime` | `now` | 目标时间。支持 `now`、`HH:mm`（如 `15:30`，若已过则顺延到明天）、或完整日期时间（如 `2026-06-12 15:30`）。 |
| `-AfterMinutes` | `0` | 从现在起等待 N 分钟。大于 0 时优先于 `-At`。 |
| `-Recent` | `30` | 交互选择列表里显示多少个最近会话。 |
| `-ParseFiles` | `300` | 最多扫描多少个 `.jsonl` 文件（按最新优先）。 |
| `-PasteDelaySeconds` | `6` | 启动 TUI 后等待多少秒再粘贴 `-Message`。 |
| `-EnterDelayMs` | `800` | 粘贴后等待多少毫秒再按回车。 |
| `-SessionId` | `""` | 直接按 UUID 恢复指定会话（支持前缀匹配），跳过选择列表。 |
| `-ProjectDir` | `""` | 只考虑原始目录匹配该路径的会话。 |
| `-AutoLatest` | 关 | 跳过选择列表，直接用最近修改的会话。 |
| `-Safe` | 关 | 启动时 **不加** `--dangerously-skip-permissions`（Claude 会正常询问权限）。 |
| `-NoWait` | 关 | 跳过等待，即使 `-At` 是未来时间也立即运行。 |
| `-NoAutoPaste` | 关 | 不自动粘贴，只把 `-Message` 复制到剪贴板由你手动粘贴。 |
| `-NoEnter` | 关 | 粘贴 `-Message` 但 **不** 自动回车（你确认后再提交）。 |

## 示例

```powershell
# 立即恢复最新会话，不发消息。
.\claude-resume-session-picker.ps1 -AutoLatest

# 90 分钟后恢复最新会话并发送指令。
.\claude-resume-session-picker.ps1 -AutoLatest -AfterMinutes 90 -Message "从我们上次停下的地方继续。"

# 在指定日期时间恢复指定会话（按 UUID 前缀）。
.\claude-resume-session-picker.ps1 -SessionId 1a2b3c4d -At "2026-06-13 06:00" -Message "跑完整测试套件并修复失败项。"

# 只看某个项目的会话，交互选择，并以安全模式运行（保留权限询问）。
.\claude-resume-session-picker.ps1 -ProjectDir "F:\my-project" -Safe

# 预约，但只粘贴不自动提交，方便你先检查。
.\claude-resume-session-picker.ps1 -At "22:00" -Message "起草迁移方案。" -NoEnter
```

## 注意事项

- **自动粘贴要求窗口在前台。** 提交动作使用 Windows `SendKeys`，它作用于当前获得焦点的窗口。触发时请让运行 Claude Code 的终端保持在最前面。脚本会（带短延迟）连按两次回车，因为 TUI 有时会吞掉第一次回车。
- **默认开启 `--dangerously-skip-permissions`**，这样预约运行时不会卡在等你点"同意"上。如果你更想保留权限询问，加 `-Safe`。无人值守的会话只跑你信任的任务。
- **UTF-8 日志。** Claude Code 的 `.jsonl` 日志是 UTF-8 编码；脚本显式以 UTF-8 读取，因此在 Windows PowerShell 5.x 上非 ASCII 路径/标题（如中文）也能正确显示。
- **等待是前台进行的。** 脚本会在终端里一直等到目标时间。如果想在注销/关闭终端后也能触发，请用任务计划程序（见下）。

## 完全无人值守运行（Windows 任务计划程序）

脚本自带的等待会占用一个打开的终端。如果你希望即使没有打开终端也能触发，可以让 **任务计划程序** 负责计时，并用 `-NoWait` 运行脚本：

```powershell
# 创建一个在 03:30 触发、恢复最新会话的一次性任务。
$action  = New-ScheduledTaskAction -Execute "powershell.exe" `
  -Argument '-NoProfile -ExecutionPolicy Bypass -File "F:\claude-1\claude-resume-session-picker.ps1" -AutoLatest -NoWait -Message "继续。"'
$trigger = New-ScheduledTaskTrigger -Once -At 3:30AM
Register-ScheduledTask -TaskName "ClaudeResume" -Action $action -Trigger $trigger
```

> 自动粘贴仍然需要一个交互式桌面会话，所以请保持用户处于登录状态（锁屏通常没问题），而不要把任务设成隐藏的服务运行。

## 许可协议

[Apache License 2.0](LICENSE) © 2026 The claude-resume-scheduler Authors。

## 免责声明

这是一个非官方的社区辅助脚本，与 Anthropic 无任何关联，也未获其背书。"Claude" 和 "Claude Code" 是 Anthropic 的商标。请自行承担使用风险，尤其是在跳过权限、无人值守运行的场景下。
