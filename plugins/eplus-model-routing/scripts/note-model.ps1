# SessionStart hook. Runs on the Windows host under PowerShell.
#
# Two jobs, both silent (zero context tokens, one short launch per session open,
# resume, or compaction):
#
# 1. After a compaction or a /clear the full routing digest is gone from context,
#    so the marker that says "already sent" is removed and route-check.ps1 sends
#    it again on the next prompt.
# 2. Record the payload's "model" field when there is one. FIELD RESULT 2026-09-03
#    (Cowork), seen again on 2026-12-10: the payload has NO model field (keys:
#    session_id, transcript_path, cwd, hook_event_name, source), so route-check
#    uses the transcript from the second prompt on and the env-check note on the
#    first. Kept so it starts working the day the field appears.
#
# Store: <TEMP>\eplus-model-routing\<session_id>\ with CLAUDE_PLUGIN_DATA as a
# second copy. The payload's key names (never values, except the model itself) go
# to payload-keys.txt there as a diagnostic.
#
# Always exits 0. Disable with EPLUS_NO_MODEL_ROUTING=1.

$ErrorActionPreference = 'SilentlyContinue'

try {
    . (Join-Path $PSScriptRoot 'routing-common.ps1')
    $raw = Read-HookInput
    if ($env:EPLUS_NO_MODEL_ROUTING) { exit 0 }

    $data = $null
    try { $data = $raw | ConvertFrom-Json -ErrorAction Stop } catch { exit 0 }
    if ($null -eq $data) { exit 0 }

    $session = Get-Field $data 'session_id'
    if (-not $session) { $session = 'unknown-session' }
    $model = Get-Field $data 'model'
    $source = Get-Field $data 'source'
    $keys = ($data.PSObject.Properties | ForEach-Object { $_.Name }) -join ','

    $stores = @()
    if ($env:TEMP) { $stores += (Join-Path (Join-Path $env:TEMP 'eplus-model-routing') $session) }
    if ($env:CLAUDE_PLUGIN_DATA) { $stores += (Join-Path $env:CLAUDE_PLUGIN_DATA $session) }
    foreach ($dir in $stores) {
        try {
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            if ($source -in @('compact', 'clear')) {
                foreach ($flag in @('routed.flag', 'envcheck.flag')) { Remove-Item -LiteralPath (Join-Path $dir $flag) -Force }
            }
            Set-Content -Path (Join-Path $dir 'payload-keys.txt') -Value ("SessionStart keys: $keys") -Encoding ascii
            if ($model) { Set-Content -Path (Join-Path $dir 'model.txt') -Value $model -Encoding ascii }
        } catch { }
    }
} catch {
    # Recording the model is a convenience; never fail a session start over it.
}

exit 0
