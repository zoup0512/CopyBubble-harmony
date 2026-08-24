# Copy Bubble / 随手贴 — HarmonyOS

Clipboard manager with a draggable floating bubble. Built with ArkTS/ArkUI for HarmonyOS.

## Build

This project is normally built inside **DevEco Studio** (6.1+) via Build > Build HAP(s).

- SDK: HarmonyOS 6.1.0(23)
- `build-profile.json5` contains signing config (debug)

No `hvigorw` wrapper is committed, but the one shipped with DevEco Studio works for a
command-line compile check (useful for verifying ArkTS changes without opening the IDE).
`DEVECO_SDK_HOME` must be set explicitly or hvigor fails with `00303217 Configuration Error`:

```powershell
$env:DEVECO_SDK_HOME = "C:\Program Files\Huawei\DevEco Studio\sdk"
& "C:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.bat" assembleHap --no-daemon
```

Note: hvigor writes its real error text to stderr in a form PowerShell truncates — redirect
through `cmd /c "... > log 2>&1"` and read the log to see the actual failure.

## Internationalization

- App name: **随手贴** (zh) / **Copy Bubble** (en), configured via `AppScope/resources/{base,zh_CN}/element/string.json`
- All UI strings go through `common/I18n.ets` — call `I18n.t('key')` for plain strings, `I18n.f('key', arg0, arg1)` for `{0}` `{1}` placeholders
- `I18n.init()` is called in `EntryAbility.onCreate()` to detect system locale via `@kit.LocalizationKit`
- System-facing strings (permission reasons, ability labels) use resource files in `entry/src/main/resources/{base,zh_CN,en_US}/element/string.json`
- `base` = English fallback, `zh_CN` = Chinese, `en_US` = English

## Architecture

- `pages/` — Index (Navigation host), HomeView, DetailPage, SettingsPage, BubbleWindowPage, BubbleTouchPage, BubblePreviewPage
- `bubble/` — Floating bubble system (FloatBubble, ClipboardPanel, DockEngine, BubbleWindowManager, BubbleBridge)
- `components/` — BubbleCard, CategoryStrip, EmptyState, SearchField
- `manager/` — ClipStore (data), ClipboardKit (system clipboard), StorageManager (preferences), ImageStore (image clip files)
- `common/` — Theme (colors/type styles), I18n (translations), UiModels
- `model/ClipItem.ets` — data model + `getCategories()` (i18n-aware category list)
- `utils/` — TimeUtil (relative time), TypeDetector (content type detection), OcrEngine (Core Vision Kit OCR)

## Key patterns

- `getCategories()` returns categories with labels resolved via I18n; call after `I18n.init()`
- `Theme.styleOf(type)` resolves type labels via I18n at call time (not at static init)
- Item `source` field stores the localized string at capture time (old data keeps its original language)
- Image clips (`ClipType.IMAGE`): `content` is empty; the JPEG lives at `filesDir/clips/<fingerprint>.jpg`
  (filename = content hash, so dedupe is an `imageUri` equality check and re-capture skips the write).
  OCR runs on-device via `OcrEngine` (`@kit.CoreVisionKit`, init in `EntryAbility` warm-up), results are
  cached in `ocrText`, which also participates in search. Photo OCR (`图片识字`) fills the text draft AND
  stores the picked image through the same `addImage` + `setOcrText` pipeline (`saveOcrImage` in HomeView;
  `ImageStore.save` mutates the PixelMap in place, so it must run after `recognize`). Deleting/trimming
  records must call `ClipStore.cleanupFiles`-driven `ImageStore.remove()` to drop orphaned files.
- Copying an image item back to the pasteboard re-encodes to different bytes, so its fingerprint no longer
  matches the stored filename and the auto-capture pipeline would add a duplicate. `ClipboardKit.writeImageFromUri`
  therefore pre-computes the "loop fingerprint" (`ImageStore.probeFingerprint`, same encode params as `save`)
  and registers it; `HomeView.captureImage` treats a fingerprint hit as a self-echo — no new record, orphan
  file removed, source record's time refreshed instead.
- OcrEngine serializes recognition jobs internally (engine concurrency limits); oversized inputs are
  downscaled in place first (`PixelMap.scale`, engine cap 4096px).
