# GymGang

<img src="Design/AppIcon/icon-E.png" width="96" alt="GymGang icon">

A native iOS workout tracker with animated 3D exercise demos, training plans, diet and body tracking, widgets and an Apple Watch app. Works offline, no account needed. English and Simplified Chinese.

[中文说明](#中文说明)

![Screenshots](Design/Screenshots/screens-en.png)

## Features

- **Workouts**: sets, supersets, rest timer with Live Activity, templates, history, records and estimated 1RM
- **Exercises**: 200+ built-in exercises, each with a 3D demo drawn in real time with Metal, a muscle map and written tips
- **Plans**: built-in programs and a plan builder based on your goal and equipment
- **Diet and body**: food log, water, fasting, weight and measurements, optional Apple Health sync
- **Widgets and Apple Watch**: home screen and lock screen widgets, watch app and complications
- **Your data**: CSV import and export, backups, optional sync with a server you host yourself

## Build

You need Xcode 27 or later. The Xcode project is generated, so it is not in the repository:

```sh
python3 Config/generate_project.py
open LiftLog.xcodeproj          # the project and scheme are still called LiftLog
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
| `LiftLog/` | iPhone app (SwiftUI, SwiftData) |
| `LiftLogWidgets/`, `LiftLogWatch/`, `LiftLogWatchWidgets/` | Widgets, watch app, complications |
| `Shared/` | Code and translations used by all targets |
| `Server/` | Optional account and sync server (Node, SQLite), see [its README](Server/README.md) |
| `Tools/Motion/` | How the 3D demos work and how to add one, see [its README](Tools/Motion/README.md) |
| `Config/` | Project generator, translation check, install script |

Source strings are Chinese and wrapped in `tr("…")`; English lives in `*/en.lproj`. After changing any text, run `python3 Config/strings.py`, which reports missing or unused translations. Most code comments are in Chinese.

## Status

Early version, not on the App Store yet. The sync server has been tested locally only, and sign-in with real Apple and Google accounts has not been tested.

Nutrition values and calorie estimates are approximate. GymGang is not medical advice.

## License

The code is released under the [MIT License](LICENSE). The GymGang name and icon (`Design/AppIcon` and the `AppIcon` assets) are not covered by it. Please use your own name and icon if you publish a modified version. The Google logo belongs to Google and is only used for the sign-in button.

---

## 中文说明

GymGang 是一款原生 iOS 健身记录 App：训练记录、3D 动作示范、训练计划、饮食和身体数据、小组件和 Apple Watch。不登录也能用，支持中英文切换。

需要 Xcode 27 以上。工程文件由脚本生成，先运行：

```sh
python3 Config/generate_project.py
open LiftLog.xcodeproj
```

想用免费 Apple 账号装到自己手机上：把 `Config/local.example.json` 复制成 `Config/local.json`，填上 `personalTeam`，把 `Config/` 和 `Shared/WidgetSnapshot.swift` 里的 `com.hebiao.gymgang` 换成自己的编号，手机和 Xcode 配对后运行 `Config/install_phone.sh`。7 天后过期，再运行一次即可。

目前是早期版本，还没有上架。同步服务器只在本机测试过，真实的 Apple 和 Google 登录还没测过。

代码使用 MIT 许可证。GymGang 的名字和图标不在授权范围内，发布修改版请换成自己的。
