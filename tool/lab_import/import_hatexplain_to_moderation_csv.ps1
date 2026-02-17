param(
    [Parameter(Mandatory = $true)]
    [string]$InputJson,

    [Parameter(Mandatory = $true)]
    [string]$OutputCsv,

    [int]$MaxRows = 0
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if (!(Test-Path $InputJson)) {
    throw "Input file not found: $InputJson"
}

function Get-MajorityLabel($annotators) {
    $counts = @{}
    if ($null -eq $annotators) { return $null }
    foreach ($a in $annotators) {
        if ($null -eq $a) { continue }
        $label = "$($a.label)".Trim().ToLowerInvariant()
        if ([string]::IsNullOrWhiteSpace($label)) { continue }
        if (!$counts.ContainsKey($label)) { $counts[$label] = 0 }
        $counts[$label] = [int]$counts[$label] + 1
    }
    if ($counts.Count -eq 0) { return $null }
    return ($counts.GetEnumerator() | Sort-Object -Property Value -Descending | Select-Object -First 1).Key
}

function To-Text($obj) {
    # Priority 1: explicit raw text fields if present
    foreach ($field in @("text", "post_text", "sentence")) {
        if ($obj.PSObject.Properties.Name -contains $field) {
            $v = "$($obj.$field)".Trim()
            if (![string]::IsNullOrWhiteSpace($v)) { return $v }
        }
    }

    # Priority 2: post_tokens array (common in HateXplain)
    if ($obj.PSObject.Properties.Name -contains "post_tokens") {
        $tokens = $obj.post_tokens
        if ($tokens -is [System.Collections.IEnumerable]) {
            $parts = @()
            foreach ($t in $tokens) {
                $s = "$t".Trim()
                if (![string]::IsNullOrWhiteSpace($s)) { $parts += $s }
            }
            if ($parts.Count -gt 0) {
                return ($parts -join " ")
            }
        }
    }

    return ""
}

Write-Host "Reading HateXplain JSON..."
$raw = Get-Content -Path $InputJson -Raw
$json = $raw | ConvertFrom-Json

$rows = New-Object System.Collections.Generic.List[object]
$count = 0

foreach ($prop in $json.PSObject.Properties) {
    $id = $prop.Name
    $item = $prop.Value
    if ($null -eq $item) { continue }

    $text = To-Text $item
    if ([string]::IsNullOrWhiteSpace($text)) { continue }

    $majority = Get-MajorityLabel $item.annotators
    if ($null -eq $majority) { continue }

    # Map labels for moderation lab:
    # normal => allow (false)
    # offensive / hatespeech => block (true)
    $shouldBlock = $false
    switch ($majority) {
        "offensive" { $shouldBlock = $true; break }
        "hatespeech" { $shouldBlock = $true; break }
        default { $shouldBlock = $false; break }
    }

    $rows.Add([pscustomobject]@{
        text         = $text
        should_block = $shouldBlock
        source_label = $majority
        source_id    = $id
    })

    $count++
    if ($MaxRows -gt 0 -and $count -ge $MaxRows) { break }
}

if ($rows.Count -eq 0) {
    throw "No valid rows extracted from $InputJson"
}

$outDir = Split-Path -Parent $OutputCsv
if (![string]::IsNullOrWhiteSpace($outDir) -and !(Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}

$rows | Export-Csv -Path $OutputCsv -NoTypeInformation -Encoding UTF8
Write-Host "Done. Wrote $($rows.Count) rows to $OutputCsv"
