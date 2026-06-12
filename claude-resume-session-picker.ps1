<#
claude-resume-session-picker.ps1

Stable Claude Code resume helper for Windows PowerShell.

Design:
  1. Scan Claude Code session jsonl files.
  2. Let the user choose a session first.
  3. Read that session's real UUID and original working directory from the jsonl content.
  4. cd to the session's original directory.
  5. Run: claude --resume <UUID> --dangerously-skip-permissions
  6. Optionally paste -Message into the interactive Claude Code prompt and press Enter.

This script deliberately does NOT use agent-xxxx as a session id.
#>

param(
    [string]$Message = "",
    [Alias("At")]
    [string]$ResetTime = "now",
    [int]$AfterMinutes = 0,
    [int]$Recent = 30,
    [int]$ParseFiles = 300,
    [int]$PasteDelaySeconds = 6,
    [int]$EnterDelayMs = 800,
    [string]$SessionId = "",
    [string]$ProjectDir = "",
    [switch]$AutoLatest,
    [switch]$Safe,
    [switch]$NoWait,
    [switch]$NoAutoPaste,
    [switch]$NoEnter
)

$ErrorActionPreference = "Stop"

# Ensure the console renders UTF-8 so Chinese paths/titles from jsonl display
# correctly on Windows PowerShell 5.x. Wrapped in try/catch for safety.
try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $OutputEncoding = [System.Text.Encoding]::UTF8
} catch {
    # If the host does not allow changing encoding, continue anyway.
}

function Write-Info {
    param([string]$Text)
    Write-Host ("[INFO]  " + $Text) -ForegroundColor Cyan
}

function Write-OK {
    param([string]$Text)
    Write-Host ("[OK]    " + $Text) -ForegroundColor Green
}

function Write-Warn {
    param([string]$Text)
    Write-Host ("[WARN]  " + $Text) -ForegroundColor Yellow
}

function Write-Err {
    param([string]$Text)
    Write-Host ("[ERROR] " + $Text) -ForegroundColor Red
}

function Test-UuidText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    return ($Text -match '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
}

function Find-FirstUuid {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $m = [regex]::Match($Text, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')
    if ($m.Success) { return $m.Value }
    return $null
}

function Normalize-PathText {
    param([string]$PathText)
    if ([string]::IsNullOrWhiteSpace($PathText)) { return "" }
    try {
        return ([System.IO.Path]::GetFullPath($PathText).TrimEnd('\','/')).ToLowerInvariant()
    } catch {
        return ($PathText.TrimEnd('\','/')).ToLowerInvariant()
    }
}

function Shorten-Text {
    param(
        [string]$Text,
        [int]$MaxLength = 70
    )
    if ([string]::IsNullOrWhiteSpace($Text)) { return "" }
    $t = ($Text -replace '\s+', ' ').Trim()
    if ($t.Length -le $MaxLength) { return $t }
    return $t.Substring(0, $MaxLength - 1) + "..."
}

function Get-ContentTextFromClaudeMessage {
    param($Content)
    if ($null -eq $Content) { return "" }

    if ($Content -is [string]) {
        return $Content
    }

    $parts = New-Object System.Collections.Generic.List[string]

    foreach ($item in @($Content)) {
        if ($null -eq $item) { continue }
        if ($item -is [string]) {
            [void]$parts.Add($item)
            continue
        }
        if ($item.text) {
            [void]$parts.Add([string]$item.text)
            continue
        }
        if ($item.content) {
            [void]$parts.Add([string]$item.content)
            continue
        }
    }

    return ($parts -join " ")
}

function Update-SessionMetadataFromJsonObject {
    param(
        $Obj,
        [ref]$SessionIdRef,
        [ref]$CwdRef,
        [ref]$TitleRef,
        [ref]$TimestampRef
    )

    if ($null -eq $Obj) { return }

    if (-not $SessionIdRef.Value) {
        $candidate = $null
        if ($Obj.sessionId) { $candidate = [string]$Obj.sessionId }
        elseif ($Obj.session_id) { $candidate = [string]$Obj.session_id }
        elseif ($Obj.conversationId) { $candidate = [string]$Obj.conversationId }
        elseif ($Obj.conversation_id) { $candidate = [string]$Obj.conversation_id }
        elseif ($Obj.id) { $candidate = [string]$Obj.id }

        $uuid = Find-FirstUuid $candidate
        if ($uuid) { $SessionIdRef.Value = $uuid }
    }

    if (-not $CwdRef.Value) {
        if ($Obj.cwd) { $CwdRef.Value = [string]$Obj.cwd }
        elseif ($Obj.projectDir) { $CwdRef.Value = [string]$Obj.projectDir }
        elseif ($Obj.project_dir) { $CwdRef.Value = [string]$Obj.project_dir }
        elseif ($Obj.workspace) { $CwdRef.Value = [string]$Obj.workspace }
    }

    if (-not $TitleRef.Value) {
        if ($Obj.type -eq "summary" -and $Obj.summary) {
            $TitleRef.Value = [string]$Obj.summary
        } elseif ($Obj.summary) {
            $TitleRef.Value = [string]$Obj.summary
        } elseif ($Obj.title) {
            $TitleRef.Value = [string]$Obj.title
        } elseif ($Obj.type -eq "user" -and $Obj.message -and $Obj.message.content) {
            $txt = Get-ContentTextFromClaudeMessage $Obj.message.content
            if (-not [string]::IsNullOrWhiteSpace($txt)) {
                $TitleRef.Value = $txt
            }
        }
    }

    if ($Obj.timestamp) {
        try {
            $TimestampRef.Value = [datetime]$Obj.timestamp
        } catch {
            # Ignore timestamp parse errors.
        }
    }
}

function Get-ClaudeSessionFromFile {
    param([System.IO.FileInfo]$File)

    $sessionId = $null
    $cwd = $null
    $title = $null
    $timestamp = $null

    if (Test-UuidText $File.BaseName) {
        $sessionId = $File.BaseName
    }

    $linesToRead = @()

    # IMPORTANT: Claude Code jsonl logs are UTF-8. On Windows PowerShell 5.x
    # Get-Content defaults to the system ANSI codepage (often GBK on zh-CN),
    # which corrupts non-ASCII paths/titles. Read as UTF-8 explicitly.
    $allLines = $null
    try {
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        $allLines = [System.IO.File]::ReadAllLines($File.FullName, $utf8)
    } catch {
        return $null
    }

    if ($allLines -and $allLines.Count -gt 0) {
        $headCount = [Math]::Min(120, $allLines.Count)
        for ($li = 0; $li -lt $headCount; $li++) { $linesToRead += $allLines[$li] }

        if ($allLines.Count -gt 120) {
            $tailStart = [Math]::Max($headCount, $allLines.Count - 120)
            for ($li = $tailStart; $li -lt $allLines.Count; $li++) { $linesToRead += $allLines[$li] }
        }
    }

    foreach ($line in $linesToRead) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }

        try {
            $obj = $line | ConvertFrom-Json -ErrorAction Stop
            Update-SessionMetadataFromJsonObject -Obj $obj `
                -SessionIdRef ([ref]$sessionId) `
                -CwdRef ([ref]$cwd) `
                -TitleRef ([ref]$title) `
                -TimestampRef ([ref]$timestamp)
        } catch {
            # Some lines may not be JSON. Ignore them.
        }

        if ($sessionId -and $cwd -and $title -and $timestamp) {
            break
        }
    }

    # Last-resort fallback only: if structured fields never yielded a sessionId,
    # scan raw lines for any UUID. This is intentionally AFTER structured parsing
    # so we never pick up a per-message uuid/parentUuid by mistake.
    if (-not $sessionId) {
        foreach ($line in $linesToRead) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            $maybe = Find-FirstUuid $line
            if ($maybe) { $sessionId = $maybe; break }
        }
    }

    if (-not (Test-UuidText $sessionId)) {
        return $null
    }

    if ([string]::IsNullOrWhiteSpace($cwd)) {
        return $null
    }

    if ([string]::IsNullOrWhiteSpace($title)) {
        $title = "(no title)"
    }

    if (-not $timestamp) {
        $timestamp = $File.LastWriteTime
    }

    return [PSCustomObject]@{
        SessionId = $sessionId
        ProjectDir = $cwd
        Title = (Shorten-Text $title 80)
        LogFile = $File.FullName
        Modified = $File.LastWriteTime
        Timestamp = $timestamp
    }
}

function Get-ClaudeSessions {
    param(
        [int]$MaxFiles = 300,
        [string]$FilterProjectDir = ""
    )

    $root = Join-Path $HOME ".claude\projects"
    if (-not (Test-Path -LiteralPath $root)) {
        throw "Claude Code log directory not found: $root"
    }

    Write-Info "Scanning Claude Code log directory: $root"

    $files = Get-ChildItem -LiteralPath $root -Recurse -Filter "*.jsonl" -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First $MaxFiles

    if (-not $files -or $files.Count -eq 0) {
        throw "No .jsonl session logs found."
    }

    $targetNorm = ""
    if (-not [string]::IsNullOrWhiteSpace($FilterProjectDir)) {
        $targetNorm = Normalize-PathText $FilterProjectDir
    }

    $sessions = New-Object System.Collections.Generic.List[object]
    $seen = @{}

    foreach ($file in $files) {
        $s = Get-ClaudeSessionFromFile -File $file
        if ($null -eq $s) { continue }

        if ($targetNorm) {
            $projNorm = Normalize-PathText $s.ProjectDir
            if ($projNorm -ne $targetNorm) { continue }
        }

        if (-not $seen.ContainsKey($s.SessionId)) {
            $seen[$s.SessionId] = $true
            [void]$sessions.Add($s)
        }
    }

    return @($sessions | Sort-Object Modified -Descending)
}

function Select-ClaudeSession {
    param(
        [object[]]$Sessions,
        [string]$WantedSessionId = "",
        [switch]$ChooseLatest
    )

    if (-not $Sessions -or $Sessions.Count -eq 0) {
        throw "No resumable sessions found."
    }

    if (-not [string]::IsNullOrWhiteSpace($WantedSessionId)) {
        $matched = @($Sessions | Where-Object {
            $_.SessionId -eq $WantedSessionId -or $_.SessionId.StartsWith($WantedSessionId)
        })

        if ($matched.Count -eq 1) {
            return $matched[0]
        }
        if ($matched.Count -gt 1) {
            throw "SessionId prefix is not unique: $WantedSessionId"
        }
        throw "SessionId not found: $WantedSessionId"
    }

    if ($ChooseLatest) {
        return $Sessions[0]
    }

    Write-Host ""
    Write-Host "Resumable Claude Code sessions:" -ForegroundColor White
    Write-Host "-------------------------------------------" -ForegroundColor DarkGray

    $count = [Math]::Min($Recent, $Sessions.Count)
    for ($i = 0; $i -lt $count; $i++) {
        $s = $Sessions[$i]
        $idx = $i + 1
        $shortId = $s.SessionId.Substring(0, 8)
        $timeText = $s.Modified.ToString("yyyy-MM-dd HH:mm")
        Write-Host ("[{0}] {1}  {2}" -f $idx, $timeText, $s.Title) -ForegroundColor White
        Write-Host ("    ID: {0}    Project: {1}" -f $shortId, $s.ProjectDir) -ForegroundColor DarkGray
    }

    Write-Host ""
    while ($true) {
        $choice = Read-Host "Select a session number (1-$count, q to quit)"
        if ($choice -eq "q" -or $choice -eq "Q") {
            throw "Cancelled by user."
        }

        $num = 0
        if ([int]::TryParse($choice, [ref]$num)) {
            if ($num -ge 1 -and $num -le $count) {
                return $Sessions[$num - 1]
            }
        }

        Write-Warn "Invalid input. Please enter a number between 1 and $count."
    }
}

function Resolve-TargetTime {
    param(
        [string]$ResetTimeText,
        [int]$DelayMinutes
    )

    $now = Get-Date

    if ($DelayMinutes -gt 0) {
        return $now.AddMinutes($DelayMinutes)
    }

    if ([string]::IsNullOrWhiteSpace($ResetTimeText)) {
        return $now
    }

    if ($ResetTimeText.Trim().ToLowerInvariant() -eq "now") {
        return $now
    }

    $text = $ResetTimeText.Trim()

    if ($text -match '^\d{1,2}:\d{2}(:\d{2})?$') {
        $parts = $text.Split(':')
        $hour = [int]$parts[0]
        $minute = [int]$parts[1]
        $second = 0
        if ($parts.Count -ge 3) { $second = [int]$parts[2] }
        $target = Get-Date -Hour $hour -Minute $minute -Second $second
        if ($target -lt $now) { $target = $target.AddDays(1) }
        return $target
    }

    try {
        return [datetime]::Parse($text)
    } catch {
        throw "Cannot parse ResetTime: $ResetTimeText. Examples: now, 15:30, 2026-06-12 15:30"
    }
}

function Wait-UntilTime {
    param([datetime]$TargetTime)

    $waitSeconds = [int][Math]::Ceiling(($TargetTime - (Get-Date)).TotalSeconds)
    if ($waitSeconds -le 0) {
        Write-Warn "Target time already passed. Running now."
        return
    }

    Write-Info "Waiting $([Math]::Floor($waitSeconds / 60))m $($waitSeconds % 60)s. Press Ctrl+C to cancel."

    $checkpoints = @(3600, 1800, 900, 300, 60, 30, 10, 5, 3, 2, 1)
    $lastRemaining = $waitSeconds

    while ((Get-Date) -lt $TargetTime) {
        $remaining = [int][Math]::Ceiling(($TargetTime - (Get-Date)).TotalSeconds)

        foreach ($cp in $checkpoints) {
            if (($lastRemaining -gt $cp) -and ($remaining -le $cp)) {
                $m = [Math]::Floor($remaining / 60)
                $s = $remaining % 60
                if ($m -gt 0) {
                    Write-Info "Remaining: ${m}m ${s}s."
                } else {
                    Write-Info "Remaining: ${s}s."
                }
            }
        }

        $lastRemaining = $remaining
        Start-Sleep -Seconds 1
    }
}

function Start-DelayedPaste {
    param(
        [string]$Text,
        [int]$DelaySeconds,
        [int]$EnterDelayMs = 800,
        [switch]$SkipEnter
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return
    }

    try {
        Set-Clipboard -Value $Text
        Write-OK "Message copied to clipboard."
    } catch {
        Write-Warn "Failed to write clipboard; auto-paste disabled. Error: $($_.Exception.Message)"
        return
    }

    # Build the Enter-sending block. Claude Code runs as a terminal TUI, and a
    # single {ENTER} right after paste is often swallowed (the TUI is still
    # ingesting the pasted text). We wait, then send ENTER, wait again, and
    # send a second ENTER as a safety net. This is the key fix for "message
    # appears but is not submitted".
    $enterBlock = @"
    Start-Sleep -Milliseconds $EnterDelayMs
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    Start-Sleep -Milliseconds 250
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
"@
    if ($SkipEnter) { $enterBlock = "" }

    $sendScript = @"
Start-Sleep -Seconds $DelaySeconds
try {
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.SendKeys]::SendWait('^v')
$enterBlock
} catch {
}
"@

    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($sendScript))

    try {
        Start-Process -FilePath "powershell.exe" -ArgumentList @("-NoProfile", "-WindowStyle", "Hidden", "-EncodedCommand", $encoded) | Out-Null
        if ($SkipEnter) {
            Write-Info "Will auto-paste Message after $DelaySeconds seconds (no auto-Enter)."
        } else {
            Write-Info "Will auto-paste Message after $DelaySeconds seconds, then press Enter (twice, ${EnterDelayMs}ms after paste). Keep this terminal window in foreground."
        }
    } catch {
        Write-Warn "Failed to start auto-paste process: $($_.Exception.Message)"
    }
}

function Invoke-ClaudeInteractiveResume {
    param(
        [string]$RealSessionId,
        [string]$SessionProjectDir,
        [switch]$UseSafeMode
    )

    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
        throw "claude command not found. Make sure Claude Code is installed and claude is on PATH."
    }

    if (-not (Test-Path -LiteralPath $SessionProjectDir)) {
        throw "Session project directory does not exist: $SessionProjectDir"
    }

    Set-Location -LiteralPath $SessionProjectDir
    Write-OK "Changed to session original directory: $SessionProjectDir"
    Write-OK "Using real Session UUID: $RealSessionId"

    $claudeArgs = @("--resume", $RealSessionId)
    if (-not $UseSafeMode) {
        $claudeArgs += "--dangerously-skip-permissions"
    }

    Write-Host ""
    Write-Info ("Running: claude " + ($claudeArgs -join " "))
    Write-Host ""

    & claude @claudeArgs
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw "claude exited with code: $exitCode"
    }
}

# Main
Write-Host ""
Write-Host "  Claude Code auto-resume helper (session picker + cd to session cwd)" -ForegroundColor White
Write-Host "  -----------------------------------------------------" -ForegroundColor DarkGray
Write-Host ""
Write-Info "Version: session-picker-2026-06-12-v7 (ASCII). UTF-8 jsonl reading; robust Enter submit (delayed + double ENTER) for the TUI."
Write-Info "This script never treats agent-xxxx as a Session ID."

try {
    $sessions = Get-ClaudeSessions -MaxFiles $ParseFiles -FilterProjectDir $ProjectDir
    if ($ProjectDir) {
        Write-OK "Filtered by project directory: $ProjectDir"
    }
    Write-OK "Resumable sessions found: $($sessions.Count)."

    $selected = Select-ClaudeSession -Sessions $sessions -WantedSessionId $SessionId -ChooseLatest:$AutoLatest

    Write-Host ""
    Write-OK "Selected session: $($selected.SessionId)"
    Write-OK "Session original directory: $($selected.ProjectDir)"
    Write-Info "Session title/first message: $($selected.Title)"

    $target = Resolve-TargetTime -ResetTimeText $ResetTime -DelayMinutes $AfterMinutes
    Write-OK "Target time: $($target.ToString('yyyy-MM-dd HH:mm:ss'))"

    if (-not [string]::IsNullOrWhiteSpace($Message)) {
        Write-Info "Message to send after resume: `"$Message`""
        Write-Info "Auto-paste delay: $PasteDelaySeconds seconds"
    }

    if (-not $NoWait) {
        Wait-UntilTime -TargetTime $target
    } else {
        Write-Warn "NoWait enabled; skipping wait."
    }

    Write-OK "Time reached. Entering Claude Code interactive interface."

    if (-not $NoAutoPaste) {
        Start-DelayedPaste -Text $Message -DelaySeconds $PasteDelaySeconds -EnterDelayMs $EnterDelayMs -SkipEnter:$NoEnter
    } elseif (-not [string]::IsNullOrWhiteSpace($Message)) {
        try {
            Set-Clipboard -Value $Message
            Write-OK "NoAutoPaste enabled; Message copied to clipboard, paste manually."
        } catch {
            Write-Warn "NoAutoPaste enabled but clipboard copy failed: $($_.Exception.Message)"
        }
    }

    Invoke-ClaudeInteractiveResume -RealSessionId $selected.SessionId -SessionProjectDir $selected.ProjectDir -UseSafeMode:$Safe
} catch {
    Write-Err $_.Exception.Message
    exit 1
}