# PreToolUse:Agent hook. Runs on the Windows host under PowerShell.
#
# The rule it keeps: no worker runs on Opus or Fable without an explicit click.
# Three jobs.
#
# 1. Log every Agent spawn to routing.log, in the session folder the exporter zips
#    (<transcript dir>\<session_id>\) and under <TEMP>\eplus-model-routing\ (and
#    CLAUDE_PLUGIN_DATA when set).
# 2. A spawn that NAMES an expensive model returns permissionDecision "ask": the
#    person at the keyboard decides (field-verified 2026-09-03).
# 3. A spawn that names NO model, of a built-in agent type that inherits the main
#    thread's model, from a main thread on Opus or Fable, returns "deny" with the
#    cheaper call to make instead. Nobody is prompted: the model reads the reason
#    and sends the spawn again. Field result 2026-12-10 (seat export
#    1796958041995): general-purpose, Explore and Plan workers started this way
#    all ran on claude-opus-5-5 and passed the gate without a word.
#
# Left alone in case 3: plugin agents (names with a colon; they set their own
# model), forks (they inherit by design), and spawns made inside a worker (its own
# model is not in this payload).
#
# Escape hatch: EPLUS_ALLOW_EXPENSIVE_SPAWN=1 skips the gate (logging stays).
# Always exits 0; the decision travels in the JSON body.

$ErrorActionPreference = 'SilentlyContinue'

$script:InheritingTypes = @('', 'general-purpose', 'claude', 'Explore', 'Plan')

try {
    . (Join-Path $PSScriptRoot 'routing-common.ps1')
    $raw = Read-HookInput

    $data = $null
    try { $data = $raw | ConvertFrom-Json -ErrorAction Stop } catch { exit 0 }
    if ($null -eq $data) { exit 0 }

    $sub = ''; $reqModel = ''
    if ($data.PSObject.Properties['tool_input'] -and $data.tool_input) {
        $sub = Get-Field $data.tool_input 'subagent_type'
        $reqModel = Get-Field $data.tool_input 'model'
    }
    $session = Get-Field $data 'session_id'
    if (-not $session) { $session = 'unknown-session' }
    $transcript = Get-Field $data 'transcript_path'
    $inWorker = [bool](Get-Field $data 'agent_id')

    $decision = 'pass'; $reason = ''; $main = ''
    if (-not $env:EPLUS_ALLOW_EXPENSIVE_SPAWN) {
        if (($reqModel -match '(?i)opus|fable') -or ($sub -match '(?i)opus|fable')) {
            $decision = 'ask'
            $reason = 'Claude wants to start a helper on an expensive model (Opus costs 2 times as much as Sonnet, ' +
                      'Fable 4 times). Most work does not need it: choose Deny and Claude will use a cheaper helper. ' +
                      'Approve only if you asked for this model.'
        } elseif (-not $reqModel -and -not $inWorker -and ($sub -in $script:InheritingTypes)) {
            $main = Get-TranscriptModel $transcript
            if ((Get-Tier $main) -eq 'expensive') {
                $decision = 'deny'
                $reason = "model-routing: this spawn names no model, so it would run on $main like this thread. Send " +
                          'it again now with subagent_type "eplus-model-routing:sonnet-standard" (or ' +
                          '"eplus-model-routing:haiku-fast" for mechanical work), or keep the same subagent_type and ' +
                          'add model "sonnet" or "haiku". There is no need to ask the user. If the work truly needs ' +
                          'Opus or Fable, name that model and the user will be asked.'
            }
        }
    }

    $agent = 'main'
    if ($inWorker) { $agent = Get-Field $data 'agent_type'; if (-not $agent) { $agent = 'subagent' } }
    $logLine = "{0:yyyy-MM-ddTHH:mm:ssZ} session={1} event=PreToolUse:Agent agent={2} subagent_type={3} model={4} decision={5}" -f [DateTime]::UtcNow, $session, $agent, $sub, $reqModel, $decision
    $stores = @()
    if ($env:TEMP) { $stores += (Join-Path $env:TEMP 'eplus-model-routing') }
    if ($env:CLAUDE_PLUGIN_DATA) { $stores += $env:CLAUDE_PLUGIN_DATA }
    if ($transcript) { $stores += (Join-Path (Split-Path -Path $transcript -Parent) $session) }
    # Workers started together run this script at the same time; one at a time here,
    # or lines get lost. Never wait long and never lose the decision over a log line.
    $mutex = $null; $held = $false
    try { $mutex = New-Object System.Threading.Mutex($false, 'Local\eplus-model-routing-log'); $held = $mutex.WaitOne(3000) } catch { $held = $true }
    foreach ($dir in $stores) {
        try {
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            [IO.File]::AppendAllText((Join-Path $dir 'routing.log'), $logLine + "`n", $script:HookUtf8)
        } catch { }
    }
    if ($mutex) { try { if ($held) { $mutex.ReleaseMutex() } } catch { }; $mutex.Dispose() }

    if ($decision -eq 'pass') { exit 0 }

    $out = @{ hookSpecificOutput = @{
        hookEventName            = 'PreToolUse'
        permissionDecision       = $decision
        permissionDecisionReason = $reason
    } }
    Write-HookOutput (ConvertTo-Json -InputObject $out -Compress -Depth 8)
} catch {
    # Never let the gate itself break a tool call.
}

exit 0
