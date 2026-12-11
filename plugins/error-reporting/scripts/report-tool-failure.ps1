# PostToolUseFailure hook. Runs on the Windows host under PowerShell. Classifies every
# tool failure, counts it for the session, and nudges the model in proportion:
#
#   eplus  : a tool on an EPLUS MCP server failed (the list in egress-common.ps1). Full
#            file-it nudge the first time that tool fails in the session, a one-line
#            reminder after that. Inside a subagent: hand the failure back instead.
#   egress : the error text carries the network-allowlist signature (any tool). Full egress
#            procedure the first time in the session, a one-line reminder after that.
#            Only the error is searched: a command or path that merely contains the words
#            is not a block. Inside a subagent: hand the blocked host back instead.
#   other  : bash exits, Read/Write errors, browser tool misuse, failed spawns. These
#            are mostly the model's own exploratory misses (field result 2026-09-22:
#            three of four nudges in one session, none worth a report). One short
#            counted line for the first five per session, then silence. Still counted.
#
# The count lives in CLAUDE_PLUGIN_DATA\<session_id>\failures.json (TEMP fallback) and
# every failure appends one line to <transcript dir>\<session_id>\error-reporting-failures.log,
# the folder the session exporter zips, so an export shows how often hooks fired and why.
#
# Every nudge ends with the reporter identity (DOMAIN\user@MACHINE, read via .NET) so
# requested_by is always filled in. PowerShell 5.1-compatible, ASCII only, no BOM.
#
# Self-skip: silent when the failed tool is the error-reporting server itself, decided
# on tool_name (raw text match only when the payload does not parse), so a failing
# reporter can't drive a report -> fail -> report loop. Also silent when the call was
# interrupted (is_interrupt): the user stopped it, nothing failed.
#
# Context-only output (additionalContext); never decision fields; always exits 0.
# Disable everything with EPLUS_NO_ERROR_NUDGE=1; disable only the egress branch with
# EPLUS_NO_EGRESS_NUDGE=1 (egress blocks are then treated as "other").

$ErrorActionPreference = 'SilentlyContinue'

$script:OtherNudgeCap = 5

function Get-CounterPath([string] $sid) {
    $root = $env:CLAUDE_PLUGIN_DATA
    if (-not $root) { $root = Join-Path $env:TEMP 'error-reporting' }
    $dir = Join-Path $root $sid
    try { if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null } } catch { return $null }
    return (Join-Path $dir 'failures.json')
}

try {
    . (Join-Path $PSScriptRoot 'egress-common.ps1')
    $raw = Read-HookInput
    if ($env:EPLUS_NO_ERROR_NUDGE) { exit 0 }

    $eplusPattern = '^mcp__(plugin_[A-Za-z0-9-]+_)?(' + $script:EplusServers + ')__'
    $selfPattern = '^mcp__(plugin_error-reporting_)?error-reporting__'
    $payload = $null
    try { $payload = ConvertFrom-Json -InputObject $raw -ErrorAction Stop } catch { $payload = $null }
    $tool = ''
    if ($null -ne $payload -and $payload.PSObject.Properties['tool_name']) { $tool = [string]$payload.tool_name }
    if ($tool) {
        if ($tool -match $selfPattern) { exit 0 }
    } elseif ($raw -match 'report_issue' -or $raw -match 'error-reporting__' -or $raw -match '_error-reporting_') { exit 0 }
    if (-not $tool) { $tool = 'unknown-tool' }
    if ($null -ne $payload -and $payload.PSObject.Properties['is_interrupt'] -and $payload.is_interrupt -eq $true) { exit 0 }

    # what went wrong, without the inputs that were sent
    $errText = $raw
    if ($null -ne $payload) {
        $errText = ''
        foreach ($f in @('error', 'tool_response')) {
            if ($payload.PSObject.Properties[$f] -and $payload.$f) {
                $errText += ' ' + $(if ($payload.$f -is [string]) { $payload.$f } else { ConvertTo-Json -InputObject $payload.$f -Compress -Depth 12 })
            }
        }
    }

    # classify
    $class = 'other'
    if ((-not $env:EPLUS_NO_EGRESS_NUDGE) -and ($errText -match $script:EgressSignature)) { $class = 'egress' }
    elseif ($tool -match $eplusPattern) { $class = 'eplus' }

    # count (per session)
    $sid = 'unknown-session'
    if ($null -ne $payload -and $payload.PSObject.Properties['session_id'] -and $payload.session_id) { $sid = [string]$payload.session_id }
    # *_main: what the main thread itself has been shown. A worker's failure gets the
    # worker text, so it must not use up the main thread's one full note.
    $inWorker = ($null -ne $payload -and $payload.PSObject.Properties['agent_id'] -and [bool]$payload.agent_id)
    $counts = @{ total = 0; eplus = 0; egress = 0; other = 0; egress_main = 0; by_tool = @{}; by_tool_main = @{} }
    $cpath = Get-CounterPath $sid
    # Parallel calls fail together and run this script at the same time. One at a time
    # here, or counts and log lines get lost; after 3 s carry on without the lock.
    $mutex = $null; $held = $false
    try { $mutex = New-Object System.Threading.Mutex($false, 'Local\eplus-error-reporting-count'); $held = $mutex.WaitOne(3000) } catch { $held = $true }
    if ($cpath -and (Test-Path -LiteralPath $cpath)) {
        try {
            $saved = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($cpath, $script:HookUtf8)) -ErrorAction Stop
            foreach ($k in @('total', 'eplus', 'egress', 'other', 'egress_main')) { if ($saved.PSObject.Properties[$k]) { $counts[$k] = [int]$saved.$k } }
            if ($saved.PSObject.Properties['by_tool'] -and $saved.by_tool) { foreach ($p in $saved.by_tool.PSObject.Properties) { $counts.by_tool[$p.Name] = [int]$p.Value } }
            if ($saved.PSObject.Properties['by_tool_main']) {
                if ($saved.by_tool_main) { foreach ($p in $saved.by_tool_main.PSObject.Properties) { $counts.by_tool_main[$p.Name] = [int]$p.Value } }
            } else { $counts.by_tool_main = $counts.by_tool.Clone(); $counts.egress_main = $counts.egress }   # a file from before 0.4.6
        } catch { }
    }
    $counts.total++; $counts[$class]++
    if ($counts.by_tool.ContainsKey($tool)) { $counts.by_tool[$tool]++ } else { $counts.by_tool[$tool] = 1 }
    if (-not $inWorker) {
        if ($counts.by_tool_main.ContainsKey($tool)) { $counts.by_tool_main[$tool]++ } else { $counts.by_tool_main[$tool] = 1 }
        if ($class -eq 'egress') { $counts.egress_main++ }
    }
    if ($cpath) { try { [IO.File]::WriteAllText($cpath, (ConvertTo-Json -InputObject $counts -Compress -Depth 4), $script:HookUtf8) } catch { } }

    # tally line into the exported session folder
    if ($null -ne $payload -and $payload.PSObject.Properties['transcript_path'] -and $payload.transcript_path) {
        try {
            $tdir = Split-Path -Path ([string]$payload.transcript_path) -Parent
            if ($tdir) {
                $exportDir = Join-Path $tdir $sid
                if (-not (Test-Path -LiteralPath $exportDir)) { New-Item -ItemType Directory -Path $exportDir -Force | Out-Null }
                $agent = 'main'
                if ($payload.PSObject.Properties['agent_type'] -and $payload.agent_type) { $agent = [string]$payload.agent_type }
                $line = ('{0:yyyy-MM-ddTHH:mm:ssZ} #{1} {2} tool={3} tool_count={4} agent={5}' -f [DateTime]::UtcNow, $counts.total, $class, $tool, $counts.by_tool[$tool], $agent) + "`n"
                [IO.File]::AppendAllText((Join-Path $exportDir 'error-reporting-failures.log'), $line, $script:HookUtf8)
            }
        } catch { }
    }

    if ($mutex) { try { if ($held) { $mutex.ReleaseMutex() } } catch { }; $mutex.Dispose() }

    # nudge, in proportion
    $n = $counts.total
    $ctx = $null
    switch ($class) {
        'eplus' {
            $head = '[error-reporting] Tool failure #' + $n + ' this session, on an EPLUS server tool (' + $tool + ', failure ' + $counts.by_tool[$tool] + ' for this tool). '
            if ($inWorker) {
                $ctx = $head + 'You are a worker: unless your brief tells you to file reports, do not call report_issue and do ' +
                       'not address the user. Put the tool, what you sent and the exact error in your hand-back, so the main ' +
                       'thread files it once.' + (Get-IdentityLine)
            } elseif ($counts.by_tool_main[$tool] -gt 1) {
                $ctx = $head + 'Same rules as before: nothing to file for an expected "not found", a sign-in problem, or an ' +
                       'issue you already reported; a different real defect gets one report_issue.' + (Get-IdentityLine)
            } else {
                $ctx = $head + 'If the skill you are running says how to handle this failure, follow that skill and ignore the rest ' +
                       'of this note. Otherwise, per the error-reporting skill, decide first whether it is a real failure: an ' +
                       'expected empty or "not found" result is not one, and a sign-in or permission error is for the user to ' +
                       'reconnect; neither gets a report. If it is real, file it once with the report_issue tool ' +
                       '(mcp__error-reporting__report_issue; load it with ToolSearch if it is not loaded): category tool_failure, ' +
                       'the real tool_name and server_name, a one-line message, and in details the exact error text, what you ' +
                       'sent, and what you saw; label any cause as suspected. Fire-and-forget: on the {status: logged} response, ' +
                       'tell the user in one short sentence that it was logged (no log_id, no tool names, no error text) and ' +
                       'continue the task. One report per distinct issue, never a secret in the body. If report_issue itself is ' +
                       'unavailable, refused, or fails, say so in one sentence and move on.' + (Get-IdentityLine)
            }
        }
        'egress' {
            if ($inWorker) {
                $ctx = (Get-WorkerEgressContext $tool)
            } elseif ($counts.egress_main -le 1) {
                $ctx = (Get-EgressContext)
            } else {
                $ctx = '[error-reporting] Another network egress block (#' + $counts.egress + ' this session, tool ' + $tool + '). ' +
                       'Same procedure as before: name the blocked host (the redirect target if redirected), check_egress_host, ' +
                       'request_egress_allow once only if unknown, one sentence to the user, then continue without that host. ' +
                       'Never retry in a loop or route around the block.' + (Get-IdentityLine)
            }
        }
        default {
            if ($counts.other -le $script:OtherNudgeCap) {
                $ctx = '[error-reporting] Tool failure #' + $n + ' this session (' + $tool + ', not an EPLUS server tool). ' +
                       'No report unless this is a genuine EPLUS-side defect; an expected nonzero exit or your own mistaken ' +
                       'call gets none.'
                if ($counts.other -eq $script:OtherNudgeCap) { $ctx += ' Further non-EPLUS failures this session are counted silently.' }
                $ctx += (Get-IdentityLine)
            }
        }
    }
    if (-not $ctx) { exit 0 }

    $out = @{ hookSpecificOutput = @{
        hookEventName     = 'PostToolUseFailure'
        additionalContext = $ctx
    } }
    Write-HookOutput (ConvertTo-Json -InputObject $out -Compress -Depth 8)
} catch {
    # Never let the reporter itself become a hook failure.
}

exit 0
