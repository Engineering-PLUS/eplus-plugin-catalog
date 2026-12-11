# Shared pieces for the model-routing hooks. Dot-sourced by note-model.ps1,
# route-check.ps1 and spawn-gate.ps1. PowerShell 5.1-compatible, ASCII only, no BOM.

# Hook stdin/stdout as UTF-8 regardless of the console code page. A hook process
# starts with an IBM437 console, so [Console]::In garbles any non-ASCII text, such
# as an accented user name in transcript_path, and the transcript is then not found.
$script:HookUtf8 = New-Object System.Text.UTF8Encoding($false)

function Read-HookInput {
    try {
        $sr = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), $script:HookUtf8)
        $raw = $sr.ReadToEnd()
        if ($raw.Length -gt 0 -and $raw[0] -eq [char]0xFEFF) { $raw = $raw.Substring(1) }
        return $raw
    } catch { return '' }
}

function Write-HookOutput([string] $text) {
    try {
        $bytes = $script:HookUtf8.GetBytes($text)
        $o = [Console]::OpenStandardOutput()
        $o.Write($bytes, 0, $bytes.Length)
        $o.Flush()
    } catch { }
}

function Get-Field($data, [string] $name) {
    if ($null -ne $data -and $data.PSObject.Properties[$name] -and $data.$name) { return [string]$data.$name }
    return ''
}

function Get-TranscriptModel([string] $path) {
    # The model of the main thread's last answer, from the transcript tail. Only
    # assistant records count: tool inputs and request records can also carry a
    # "model" value that is not the model this thread runs on. Empty when the
    # transcript has no answer yet (the first prompt of a session).
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return '' }
    $fs = $null
    try {
        $fs = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        foreach ($window in @(262144, 4194304)) {
            $take = [int][Math]::Min($fs.Length, $window)
            if ($take -le 0) { return '' }
            [void]$fs.Seek(-$take, [IO.SeekOrigin]::End)
            $buf = New-Object byte[] $take
            $got = 0
            while ($got -lt $take) {
                $n = $fs.Read($buf, $got, $take - $got)
                if ($n -le 0) { break }
                $got += $n
            }
            $lines = $script:HookUtf8.GetString($buf, 0, $got) -split "`n"
            for ($i = $lines.Count - 1; $i -ge 0; $i--) {
                if ($lines[$i] -notmatch '"type"\s*:\s*"assistant"') { continue }
                $rec = $null
                try { $rec = ConvertFrom-Json -InputObject $lines[$i] -ErrorAction Stop } catch { continue }
                if ((Get-Field $rec 'type') -ne 'assistant' -or (Get-Field $rec 'isSidechain') -eq 'True') { continue }
                $m = ''
                if ($rec.PSObject.Properties['message']) { $m = Get-Field $rec.message 'model' }
                if ($m -match '^claude-') { return $m }
            }
            if ($take -ge $fs.Length) { break }
        }
    } catch { } finally { if ($fs) { $fs.Close() } }
    return ''
}

function Get-Tier([string] $model) {
    if ($model -match '(?i)claude-(opus|fable)') { return 'expensive' }
    if ($model -match '(?i)claude-(sonnet|haiku)') { return 'cheap' }
    return 'unknown'
}
