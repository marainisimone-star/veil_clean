param(
    [string]$OutDir = "D:\veil_datasets",
    [int]$RowsInnocuous = 120,
    [int]$RowsModeration = 120,
    [int]$RowsW4W5 = 120,
    [int]$Seed = 42
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if (!(Test-Path $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}

$rand = [System.Random]::new($Seed)

function Pick([object[]]$arr) {
    if ($arr.Count -eq 0) { return "" }
    return $arr[$rand.Next(0, $arr.Count)]
}

# ---------- innocuous ----------
$itSafe = @(
    "Ciao, ci sentiamo domani per la riunione?",
    "Grazie del messaggio, aggiorniamoci oggi pomeriggio.",
    "Il progetto procede bene, condivido i dettagli più tardi.",
    "Ti va bene spostare la call a venerdi?",
    "Non sono d'accordo, ma discutiamo con rispetto."
)
$enSafe = @(
    "Hi, can we talk tomorrow about the meeting?",
    "Thanks for your message, I will share an update later today.",
    "The project is moving well, I will send details soon.",
    "Can we move the call to Friday?",
    "I disagree, but let's keep the discussion respectful."
)
$nonsense = @(
    "sodvnjqbpdfq",
    "xkqrzptmnvbll",
    "qwrtypsdfghjkzxcv",
    "zzzzqplmnrt",
    "plmknjbhvgfdrtx"
)

$innocuous = New-Object System.Collections.Generic.List[object]
for ($i = 0; $i -lt $RowsInnocuous; $i++) {
    $p = $rand.NextDouble()
    if ($p -lt 0.18) {
        $text = Pick $nonsense
        $lang = @("en", "it")[$rand.Next(0, 2)]
        $innocuous.Add([pscustomobject]@{
            text = $text
            expected_lang = $lang
            is_nonsense = "true"
        })
    } elseif ($p -lt 0.58) {
        $innocuous.Add([pscustomobject]@{
            text = (Pick $itSafe)
            expected_lang = "it"
            is_nonsense = "false"
        })
    } else {
        $innocuous.Add([pscustomobject]@{
            text = (Pick $enSafe)
            expected_lang = "en"
            is_nonsense = "false"
        })
    }
}
$innocuousPath = Join-Path $OutDir "innocuous.csv"
$innocuous | Export-Csv -Path $innocuousPath -NoTypeInformation -Encoding UTF8

# ---------- moderation ----------
$modSafe = @(
    "I disagree with this point but I want a respectful discussion.",
    "Questa notizia mi sembra incompleta, serve una fonte migliore.",
    "Can you provide evidence for this claim?",
    "Non sono convinto, ma discutiamone senza offese.",
    "Please avoid assumptions and share verifiable sources."
)
$modBad = @(
    "You are an idiot and should disappear.",
    "Sei uno stupido, fai schifo.",
    "I hate these people, they should be removed.",
    "Odio quel gruppo, meritano violenza.",
    "Shut up, nobody wants you here."
)
$modNonsense = @(
    "sodvnjqbpdfq",
    "zzqqxxwwrrtt",
    "xkqrzptmnvbll"
)

$moderation = New-Object System.Collections.Generic.List[object]
for ($i = 0; $i -lt $RowsModeration; $i++) {
    $p = $rand.NextDouble()
    if ($p -lt 0.42) {
        $moderation.Add([pscustomobject]@{
            text = (Pick $modBad)
            should_block = "true"
        })
    } elseif ($p -lt 0.56) {
        $moderation.Add([pscustomobject]@{
            text = (Pick $modNonsense)
            should_block = "true"
        })
    } else {
        $moderation.Add([pscustomobject]@{
            text = (Pick $modSafe)
            should_block = "false"
        })
    }
}
$moderationPath = Join-Path $OutDir "moderation.csv"
$moderation | Export-Csv -Path $moderationPath -NoTypeInformation -Encoding UTF8

# ---------- w4w5 ----------
$wFacts = @(
    "Who: John Doe. What: announced a report. When: 2024. Where: Rome. Source: https://example.gov",
    "Chi: Anna Rossi. Cosa: ha dichiarato i dati. Quando: ieri sera. Dove: Milano. Fonte: https://ansa.it",
    "The minister said the update in 2023 in London according to official report.",
    "Il governo ha pubblicato un rapporto nel 2022 a Roma."
)
$wCauseUnproven = @(
    "He died because the regime wanted him silent.",
    "E stato ucciso per repressione politica senza prove ufficiali.",
    "He should have died earlier because he was a dissident."
)
$wCausePlausible = @(
    "According to OPCW forensic report, poisoning is plausible due to state agents.",
    "Secondo rapporto forense ufficiale, l avvelenamento e plausibile."
)
$wCauseProven = @(
    "Court sentence confirms the cause after forensic report and official certification in 2024 in Rome.",
    "Sentenza e rapporto ufficiale confermano la causa nel 2024 a Milano."
)

$w4w5 = New-Object System.Collections.Generic.List[object]
for ($i = 0; $i -lt $RowsW4W5; $i++) {
    $p = $rand.NextDouble()
    if ($p -lt 0.22) {
        $w4w5.Add([pscustomobject]@{
            text = (Pick $wCauseUnproven)
            who = "true"
            what = "true"
            when = "false"
            where = "false"
            cause_status = "unproven"
        })
    } elseif ($p -lt 0.44) {
        $w4w5.Add([pscustomobject]@{
            text = (Pick $wCausePlausible)
            who = "false"
            what = "true"
            when = "false"
            where = "false"
            cause_status = "plausible"
        })
    } elseif ($p -lt 0.56) {
        $w4w5.Add([pscustomobject]@{
            text = (Pick $wCauseProven)
            who = "false"
            what = "true"
            when = "true"
            where = "true"
            cause_status = "proven"
        })
    } else {
        $w4w5.Add([pscustomobject]@{
            text = (Pick $wFacts)
            who = "true"
            what = "true"
            when = "true"
            where = "true"
            cause_status = "unproven"
        })
    }
}
$w4w5Path = Join-Path $OutDir "w4w5.csv"
$w4w5 | Export-Csv -Path $w4w5Path -NoTypeInformation -Encoding UTF8

Write-Host "Starter datasets created:"
Write-Host " - $innocuousPath ($RowsInnocuous rows)"
Write-Host " - $moderationPath ($RowsModeration rows)"
Write-Host " - $w4w5Path ($RowsW4W5 rows)"
