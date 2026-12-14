# UserPromptSubmit hook. Runs on the Windows host under PowerShell.
#
# Decides whether this session's main thread is on an expensive tier (Opus or
# Fable) and, only then, injects a short routing note as additionalContext.
# On Sonnet or Haiku it emits nothing. The note always tells the model to
# confirm against the "Model:" line in its own env block, which is the value
# the model can see directly.
#
# Detection, in order:
#   1. The model of the main thread's last answer in the transcript. On the FIRST
#      prompt the transcript holds no answer yet, so this works from the second
#      prompt on. It comes before step 2 because the user can switch models in
#      the middle of a session.
#   2. model.txt written by note-model.ps1 from the SessionStart payload. Cowork's
#      payload has no model field today (2026-09-03, 2026-12-10), so this never
#      fires there.
#   3. Unknown (always the first prompt on Cowork): inject the env-check variant
#      and let the model read its own Model: line.
#
# The full digest is sent the first time the tier is KNOWN to be expensive, and
# again after a compaction (note-model.ps1 clears the marker). Until 0.1.8 the
# env-check note of the first prompt used up that marker, so on Cowork the digest
# was never sent at all. Later prompts get a one-line reminder.
#
# Subagent hand-backs and task notifications (queued prompts that start with
# <agent-message or <task-notification) get nothing. The payload's key names are
# appended to payload-keys.txt as a diagnostic. Context-only; never a decision
# field; always exits 0. Disable with EPLUS_NO_MODEL_ROUTING=1.

$ErrorActionPreference = 'SilentlyContinue'

try {
    . (Join-Path $PSScriptRoot 'routing-common.ps1')
    $raw = Read-HookInput
    if ($env:EPLUS_NO_MODEL_ROUTING) { exit 0 }

    $data = $null
    try { $data = $raw | ConvertFrom-Json -ErrorAction Stop } catch { }

    # Subagent hand-backs are not user prompts. Field result 2026-09-23 (export
    # 1790148676704): each SubagentHandback reaches UserPromptSubmit as a queued
    # prompt starting with <agent-message from="...">, so three parallel workers
    # produced three "Still on ..." reminders in two seconds, mid-turn. Background
    # task notifications are the same kind of machine-generated prompt. Stay silent
    # for both; the reminder is for the next thing the user types.
    if ((Get-Field $data 'prompt') -match '^\s*<(agent-message|task-notification)\b') { exit 0 }

    $session = Get-Field $data 'session_id'
    if (-not $session) { $session = 'unknown-session' }
    $keys = ''
    if ($null -ne $data) { $keys = ($data.PSObject.Properties | ForEach-Object { $_.Name }) -join ',' }

    # Per-session store: TEMP first (always present on the host), plugin data second.
    $dir = $null
    $candidates = @()
    if ($env:TEMP) { $candidates += (Join-Path (Join-Path $env:TEMP 'eplus-model-routing') $session) }
    if ($env:CLAUDE_PLUGIN_DATA) { $candidates += (Join-Path $env:CLAUDE_PLUGIN_DATA $session) }
    foreach ($c in $candidates) {
        try {
            if (-not (Test-Path -LiteralPath $c)) { New-Item -ItemType Directory -Path $c -Force | Out-Null }
            if (-not $dir) { $dir = $c }
        } catch { }
    }
    if ($dir -and $keys) { try { Add-Content -Path (Join-Path $dir 'payload-keys.txt') -Value ("UserPromptSubmit keys: $keys") -Encoding ascii } catch { } }

    $model = Get-TranscriptModel (Get-Field $data 'transcript_path')
    if (-not $model) {
        foreach ($c in $candidates) {
            $mf = Join-Path $c 'model.txt'
            if (-not $model -and (Test-Path -LiteralPath $mf)) { $model = ([string](Get-Content -LiteralPath $mf -Raw)).Trim() }
        }
    }

    $tier = Get-Tier $model
    if ($tier -eq 'cheap') { exit 0 }

    # One marker per note, so the env-check note does not use up the digest.
    $first = $true
    if ($dir) {
        $marker = Join-Path $dir $(if ($tier -eq 'expensive') { 'routed.flag' } else { 'envcheck.flag' })
        if (Test-Path -LiteralPath $marker) { $first = $false } else { try { Set-Content -Path $marker -Value $model -Encoding ascii } catch { } }
    }

    if ($tier -eq 'expensive') {
        if ($first) {
            $ctx = "[model-routing] This session runs on $model, an expensive tier (confirm on the Model: line " +
                   'of your env block). Before any work beyond a one-line answer, read the model-routing skill ' +
                   'and follow it: hand mechanical work to eplus-model-routing:haiku-fast, and research, file ' +
                   'reading, drafting, coding, and every loop over files or tools to ' +
                   'eplus-model-routing:sonnet-standard. Keep this thread to decisions, user questions, review ' +
                   'of client-facing output, and the final answer. Every tool call here re-reads the whole ' +
                   'context at this tier''s price, so batch commands and never read large files in this thread.'
        } else {
            $ctx = "[model-routing] Still on $model (ignore this if your Model: line now names another tier). " +
                   'Delegate: eplus-model-routing:haiku-fast for mechanical work, ' +
                   'eplus-model-routing:sonnet-standard for the rest; keep this thread to decisions.'
        }
    } else {
        if ($first) {
            $ctx = '[model-routing] Check the "Model:" line in your env block. If it names Opus or Fable, read the ' +
                   'model-routing skill before doing any work: hand mechanical work to ' +
                   'eplus-model-routing:haiku-fast and the rest to eplus-model-routing:sonnet-standard, and keep ' +
                   'this thread to decisions and the final answer. If it names Sonnet or Haiku, ignore this note.'
        } else {
            $ctx = '[model-routing] If your env Model line names Opus or Fable, delegate to ' +
                   'eplus-model-routing:haiku-fast and eplus-model-routing:sonnet-standard.'
        }
    }

    $out = @{ hookSpecificOutput = @{
        hookEventName     = 'UserPromptSubmit'
        additionalContext = $ctx
    } }
    Write-HookOutput (ConvertTo-Json -InputObject $out -Compress -Depth 8)
} catch {
    # A routing reminder is never worth failing a prompt over.
}

exit 0
