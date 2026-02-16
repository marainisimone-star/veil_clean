# Veil Release Candidate Checklist

## Mobile (Android)
- Launch app in `--release` and verify no startup crash.
- Send 5 normal chat messages and verify immediate appearance.
- In covert chat, send message and verify innocuous preview + post in thread.
- Force weak connection, send message, verify bubble becomes `failed` and retry icon works.
- Verify hidden panel unlock and panic return to innocuous.
- Send photo attachment from camera, verify no crash.
- In Social, post normal text, then nonsense text and verify nonsense is blocked.
- In Social, open link preview and verify no yellow/black overflow strip.
- Edit and delete single comment in showcase.
- Tap mini-map and verify external map opening.

## Windows
- Launch app and verify no UI freeze in feed/inbox switch.
- Verify hidden panel auth flow responsiveness.
- Post in Social from feed input and from detail input.
- Verify single comment delete from showcase detail.
- Verify link preview renders without overflow.
- Verify video showcase preview opens without blocking UI.

## Regression Gate (Required)
- `flutter analyze` returns no issues.
- `flutter test` returns all tests passed.
