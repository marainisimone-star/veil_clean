# Social Feed Test Isolation (DEV/TEST Only)

This project now includes an isolated recommendation test lab that is not part of app runtime routes or production execution paths.

## What Is Isolated

- Synthetic data generation:
  - `tool/social_feed_lab/synthetic_data.dart`
- In-memory test database:
  - `tool/social_feed_lab/in_memory_db.dart`
- Ranking evaluation metrics:
  - `tool/social_feed_lab/metrics.dart`
  - `Precision@K`, `Recall@K`, `F1@K`, `NDCG@K`
- Evaluation runner:
  - `tool/social_feed_lab/evaluator.dart`
  - `tool/social_feed_lab.dart`

All of these are under `tool/` and are not wired into Flutter app routes (`lib/routes`) or screens.

## Production Safety

- No test route is registered in the app router.
- No synthetic generator is imported by app runtime screens/services.
- No evaluator entrypoint is callable from production UI.
- Runner refuses product mode:
  - `tool/social_feed_lab.dart` exits if `dart.vm.product == true`.

## Data Separation

- Lab DB is in-memory only (`SocialFeedInMemoryDb`).
- Output artifacts are written under:
  - `dev_artifacts/social_feed_lab/`
- Artifacts are excluded from VCS via `.gitignore`:
  - `/dev_artifacts/`
  - `/.social_feed_lab/`
  - `*.socialfeed.db`

This keeps test outputs out of normal source control and prevents accidental inclusion in production backup flows.

## How To Run (DEV/TEST)

```bash
dart run tool/social_feed_lab.dart --seed 42 --users 40 --items 260 --interactions 24 --k 10
```

Example output:

- `dev_artifacts/social_feed_lab/latest.json`
- Console summary with Precision/Recall/F1/NDCG.

## GO / NO-GO Thresholds

The lab runner includes a go/no-go gate:

- Default threshold:
  - `--min-ndcg 0.75`
- Optional additional thresholds:
  - `--min-precision`
  - `--min-recall`
  - `--min-f1`

Example:

```bash
dart run tool/social_feed_lab.dart --seed 42 --users 40 --items 260 --interactions 24 --k 10 --min-ndcg 0.78
```

Runner behavior:

- Prints `GO` when all thresholds are satisfied.
- Prints `NO-GO` when at least one threshold fails.
- Exit code:
  - `0` => GO
  - `3` => NO-GO

## Validation Tests

- `test/social_feed_lab_test.dart`
- Run:

```bash
flutter test test/social_feed_lab_test.dart
```
