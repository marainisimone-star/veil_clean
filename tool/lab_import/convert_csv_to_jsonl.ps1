param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("innocuous", "moderation", "w4w5")]
    [string]$Lab,

    [Parameter(Mandatory = $true)]
    [string]$InputCsv,

    [Parameter(Mandatory = $true)]
    [string]$OutputJsonl
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function To-Bool($v) {
    if ($null -eq $v) { return $false }
    $s = "$v".Trim().ToLowerInvariant()
    return @("1", "true", "yes", "y") -contains $s
}

function Normalize-Lang($v) {
    $s = "$v".Trim().ToLowerInvariant()
    if ($s -eq "it") { return "it" }
    return "en"
}

function Normalize-Cause($v) {
    $s = "$v".Trim().ToLowerInvariant()
    if ($s -eq "plausible") { return "plausible" }
    if ($s -eq "proven") { return "proven" }
    return "unproven"
}

if (!(Test-Path $InputCsv)) {
    throw "Input CSV not found: $InputCsv"
}

$rows = Import-Csv -Path $InputCsv
if ($rows.Count -eq 0) {
    throw "CSV is empty: $InputCsv"
}

$outDir = Split-Path -Parent $OutputJsonl
if (![string]::IsNullOrWhiteSpace($outDir) -and !(Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$writer = New-Object System.IO.StreamWriter($OutputJsonl, $false, $utf8NoBom)
try {
    $count = 0
    foreach ($r in $rows) {
        switch ($Lab) {
            "innocuous" {
                # Required CSV headers: text, expected_lang, is_nonsense
                if ([string]::IsNullOrWhiteSpace($r.text)) { continue }
                $obj = [ordered]@{
                    text          = "$($r.text)"
                    expected_lang = Normalize-Lang $r.expected_lang
                    is_nonsense   = To-Bool $r.is_nonsense
                }
            }
            "moderation" {
                # Required CSV headers: text, should_block
                if ([string]::IsNullOrWhiteSpace($r.text)) { continue }
                $obj = [ordered]@{
                    text         = "$($r.text)"
                    should_block = To-Bool $r.should_block
                }
            }
            "w4w5" {
                # Required CSV headers: text, who, what, when, where, cause_status
                if ([string]::IsNullOrWhiteSpace($r.text)) { continue }
                $obj = [ordered]@{
                    text         = "$($r.text)"
                    who          = To-Bool $r.who
                    what         = To-Bool $r.what
                    when         = To-Bool $r.when
                    where        = To-Bool $r.where
                    cause_status = Normalize-Cause $r.cause_status
                }
            }
            default {
                throw "Unsupported lab: $Lab"
            }
        }

        $json = $obj | ConvertTo-Json -Compress
        $writer.WriteLine($json)
        $count++
    }

    Write-Host "Done. Wrote $count records to $OutputJsonl"
}
finally {
    $writer.Dispose()
}
