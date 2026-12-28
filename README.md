# GymGang

<img src="Design/AppIcon/icon-E.png" width="96" alt="GymGang icon">

A native iOS workout tracker with animated 3D exercise demos, training plans, voice logging, a social feed, widgets and an Apple Watch app. Training works offline with no account. English and Simplified Chinese.

English | [简体中文](README.zh-CN.md)

![Screenshots](Design/Screenshots/screens-en.png)

## Features

- **Workouts**: one set at a time, with the bar drawn using the real plates you need; adjust with one tap and switch between lb and kg. Supersets, rest timer with Live Activity, templates, history, records and estimated 1RM
- **Voice**: there is a microphone on every page, so you can say “start push day” or “what did I bench last time”. While training, say “45 each side for 8” or “3 sets of 10 at 135” from the Lock Screen, Action button, Siri or the app; plates and bar weight are added up for you. Also say “add squats, 4 sets of 8”, “swap bench for push-ups” or “set rest to two minutes”: rules handle common phrases and Apple's on-device model sorts the rest (needs Apple Intelligence). Changes are made right away, and one tap or saying “undo” takes them back. Speech is turned into text on the iPhone when it supports that
- **Claude or GPT for voice (optional)**: the default is Apple on-device, free and offline. Under Profile → Voice you can pick a Claude or GPT model and enter your own API key, kept in the iPhone's keychain. It then handles several requests in one sentence, asks when something is unclear, and changes your training plan after showing you before and after. The model list shows how each one did on the same 120 test requests. Models live in one list: `GymGang/Features/Voice/VoiceModels.swift`
- **Exercises**: 200+ built-in exercises, each with a 3D demo drawn in real time with Metal, a muscle map and written tips
- **Plans**: built-in programs and a plan builder based on your goal and equipment
- **Moments**: finished workouts are posted publicly by default (you can turn this off), or only to friends, to people you choose, or not at all. Like, comment, mention, add friends by QR code, and share a picture to WeChat. Needs an account and a server
- **Body**: weight, measurements and progress photos, optional Apple Health sync. The food log is hidden until you turn it on in Settings
- **Widgets and Apple Watch**: home screen and lock screen widgets, watch app and complications
- **Your data**: CSV import and export, backups, optional sync with a server you host yourself

## Build

You need Xcode 27 or later. The Xcode project is generated, so it is not in the repository:

```sh
python3 Config/generate_project.py
open GymGang.xcodeproj
```

If Xcode asks for the Metal toolchain, run `xcodebuild -downloadComponent MetalToolchain`.

**Run on your own iPhone with a free Apple account**

1. Copy `Config/local.example.json` to `Config/local.json` and fill in `personalTeam`.
2. Replace `com.hebiao.gymgang` with your own identifier in `Config/` and `Shared/WidgetSnapshot.swift`.
3. Pair your iPhone with Xcode, then run `Config/install_phone.sh`.

Free signing expires after 7 days; run the script again to renew. This version has no watch app or sign-in.

## Layout

| Path | Contents |
|---|---|
| `GymGang/` | iPhone app (SwiftUI, SwiftData) |
| `GymGangWidgets/`, `GymGangWatch/`, `GymGangWatchWidgets/` | Widgets, watch app, complications |
| `Shared/` | Code and translations used by all targets |
| `Server/` | Optional server for accounts, sync and Moments (Node, SQLite), see [its README](Server/README.md) |
| `Tools/Motion/` | How the 3D demos work and how to add one, see [its README](Tools/Motion/README.md) |
| `Config/` | Project generator, translation check, install script |

Source strings are Chinese and wrapped in `tr("…")`; English lives in `*/en.lproj`. After changing any text, run `python3 Config/strings.py`, which reports missing or unused translations. Most code comments are in Chinese.

## Status

Early version, not on the App Store yet. The server for accounts, sync and Moments has been tested locally only, and sign-in with real Apple and Google accounts has not been tested.

Nutrition values and calorie estimates are approximate. GymGang is not medical advice.

## License

The code is released under the [MIT License](LICENSE). The GymGang name and icon (`Design/AppIcon` and the `AppIcon` assets) are not covered by it. Please use your own name and icon if you publish a modified version. The Google logo belongs to Google and is only used for the sign-in button.
