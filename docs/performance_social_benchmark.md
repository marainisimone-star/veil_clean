# Social Performance Benchmark (Mobile + Windows)

## Goal
Measure feed/messaging responsiveness before and after optimizations.

## Test Matrix
1. Open `Inbox` from app launch.
2. Open `Hidden Panel` from thread.
3. Send text message in thread.
4. Open `Social` feed with 10+ showcases.
5. Scroll feed top -> bottom.
6. Open showcase with link post.

## Profile Commands
### Android
```powershell
flutter run -d R5GYC2Y1ENH --profile
```

### Windows
```powershell
flutter run -d windows --profile
```

## Capture Frame Timing
In DevTools (Performance):
1. Start recording.
2. Execute the 6 test steps.
3. Stop recording.
4. Save:
- average raster time
- average UI thread frame time
- jank frames count

## Latency Stopwatch (manual)
For each step, measure:
- tap-to-first-visible-response (ms)
- tap-to-final-state (ms)

Recommended target:
- tap response < 120ms
- final state < 500ms for local actions
- < 1200ms for network-backed actions

## Pass/Fail
- PASS: no visible stutter + no frozen frames over 1s.
- FAIL: repeated skipped frames, delayed visual response, or thread lockups.
