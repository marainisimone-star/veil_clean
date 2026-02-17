# AI Labs (DEV/TEST Only)

You now have 4 isolated labs, all outside app runtime (`tool/`) and not accessible from production routes.

## 1) Social Feed Lab

```bash
dart run tool/social_feed_lab.dart --seed 42 --users 40 --items 260 --interactions 24 --k 10
```

## 2) Innocuous Text Lab (multilingual)

```bash
dart run tool/innocuous_text_lab.dart --seed 17 --size 180
```

## 3) Moderation Lab (inappropriate language)

```bash
dart run tool/moderation_lab.dart --seed 23 --size 220
```

## 4) 4W/5W Lab (Who/What/When/Where + Why cause status)

```bash
dart run tool/w4w5_lab.dart --seed 31 --size 150
```

All labs output JSON reports under `dev_artifacts/`.

## External Data Ingestion

Each lab supports external dataset import:

```bash
dart run tool/<lab>.dart --dataset path/to/data.jsonl
```

Supported formats:

- `.jsonl` (one JSON object per line)
- `.json` (array of JSON objects)
- `.csv`

### Expected fields

- `innocuous_text_lab`:
  - `text`, `expected_lang` (`it|en`), `is_nonsense` (`true|false`)
- `moderation_lab`:
  - `text`, `should_block` (`true|false`)
- `w4w5_lab`:
  - `text`, `who`, `what`, `when`, `where` (`true|false`), `cause_status` (`unproven|plausible|proven`)

## CSV -> JSONL Automatic Conversion (PowerShell)

Script:

- `tool/lab_import/convert_csv_to_jsonl.ps1`

Examples:

```powershell
powershell -ExecutionPolicy Bypass -File tool/lab_import/convert_csv_to_jsonl.ps1 -Lab innocuous -InputCsv D:\veil_datasets\innocuous.csv -OutputJsonl D:\veil_datasets\innocuous.jsonl
powershell -ExecutionPolicy Bypass -File tool/lab_import/convert_csv_to_jsonl.ps1 -Lab moderation -InputCsv D:\veil_datasets\moderation.csv -OutputJsonl D:\veil_datasets\moderation.jsonl
powershell -ExecutionPolicy Bypass -File tool/lab_import/convert_csv_to_jsonl.ps1 -Lab w4w5 -InputCsv D:\veil_datasets\w4w5.csv -OutputJsonl D:\veil_datasets\w4w5.jsonl
```

## Export Moderation Rules To App

Generate a Dart override file from moderation dataset so app moderation is updated at next run/build:

```powershell
dart run tool/lab_import/export_moderation_rules.dart --dataset D:\veil_datasets\moderation_from_hatexplain.jsonl
```

Output file:

- `lib/generated/moderation_rules_override.g.dart`

Then rebuild app:

```powershell
flutter run -d R5GYC2Y1ENH
```

CSV templates:

- `docs/lab_templates/innocuous_template.csv`
- `docs/lab_templates/moderation_template.csv`
- `docs/lab_templates/w4w5_template.csv`

## Generate Bigger Starter CSVs (Automatic)

If you want ready-to-use larger starter datasets:

```powershell
powershell -ExecutionPolicy Bypass -File tool/lab_import/generate_starter_datasets.ps1 -OutDir D:\veil_datasets -RowsInnocuous 120 -RowsModeration 120 -RowsW4W5 120 -Seed 42
```

## GO / NO-GO

Each lab has thresholds and returns:

- exit code `0` => GO
- exit code `3` => NO-GO

Use `$LASTEXITCODE` in PowerShell to automate decisions.
