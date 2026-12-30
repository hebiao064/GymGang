<div align="center">

<img src="Design/Screenshots/icon.png" width="80" alt="The GymGang icon: a winking yellow Labrador with a dumbbell in its mouth">

# GymGang

A workout log for iPhone and Apple Watch. Say what you lifted, and it’s logged.

[简体中文](README.zh-CN.md) · Not on the App Store yet · [Build it in Xcode](#build)

<img src="Design/Screenshots/voice-en.gif" width="270" alt="Tapping the microphone during bench press and saying “45 each side, did 8”. GymGang logs 135 lb for 8 reps and starts the rest timer.">

**“45 each side, did 8.”**<br>
GymGang adds the 45 lb bar and logs 135 lb × 8.<br>
Leave out “did” and it only fills in the next set.

</div>

## See it work

<table align="left"><tr><td width="245"><img src="Design/Screenshots/training-en.gif" width="245" alt="Adding weight and a rep during bench press while the plates on the bar change, tapping Done, resting, then switching to incline dumbbell presses"><br><b>Or just tap</b><br>The bar shows which plates to load, and warm-ups are counted apart. Switch exercises any time. Unfinished sets wait.</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/template-voice-en.gif" width="245" alt="Saying a new push day template out loud. The exercises, sets and weights fill in, and Save adds it to the list on the home page."><br><b>Say a whole template</b><br>“New push day template, bench press 5 sets of 8 at 135 pounds, then triceps pushdowns.” Check it, then save.</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/reorder-en.gif" width="245" alt="Holding an exercise in the template editor, dragging it down the list and back up"><br><b>Drag to reorder</b><br>Hold an exercise and move it. Each set can have its own weight and reps, like 135×10, 155×8, 175×5.</td></tr></table>
<br clear="all">

<table align="left"><tr><td width="245"><img src="Design/Screenshots/exercises-en.gif" width="245" alt="Scrolling the exercise library, opening an exercise and turning its 3D figure with a finger"><br><b>219 exercises in 3D</b><br>Pick a body part on the left. Not sure how one goes? Open it and turn the figure to see any side.</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/finish-en.gif" width="245" alt="Finishing the last set, reading the workout summary, choosing Public or Friends and tapping Finish &amp; share. The workout then shows up in Moments."><br><b>Finish &amp; share</b><br>See what you did. Share it with everyone or just friends, or tap Finish to keep it to yourself.</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/moments-en.gif" width="245" alt="Scrolling workouts in Moments, where each post shows its exercises, then opening one to see every set"><br><b>See what friends lifted</b><br>Posts show the exercises. Open one for every weight and rep, or save it as a template.</td></tr></table>
<br clear="all">

<table align="left"><tr><td width="245"><img src="Design/Screenshots/friend-template-en.gif" width="245" alt="Opening a friend’s workout template and saving a copy"><br><b>Use a friend’s template</b><br>Save a copy to change it, or start it right away.</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/rest-en.gif" width="245" alt="Finishing a set, then watching the rest countdown in the Dynamic Island and on the Lock Screen"><br><b>Rest with the phone locked</b><br>The countdown follows you to the Lock Screen and the Dynamic Island.</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/watch-en.gif" width="245" alt="On Apple Watch: turning the crown to change reps and weight, finishing the set, resting, then fixing the set just logged"><br><b>Turn the crown</b><br>Set the weight and reps, then tap Done. Start on your watch and your phone follows live. No phone nearby? It catches up once they reconnect.</td></tr></table>
<br clear="all">

## Also in the app

- Train offline, without an account, in English or Simplified Chinese, by day or night colors.
- Say “swap bench for push-ups” when the bench is taken, or “undo” when it got you wrong.
- Log a set from Siri or the Action button.
- Follow a built-in plan, or make one for the equipment you have.
- Press and hold another exercise to make a superset with the current one, and the app alternates them. Press and hold again to split them up.
- Add a warm-up set, and the app suggests a lighter weight.
- If you change a workout that came from a template, choose at the end which changes the template keeps.
- Back up your log, or move it in or out as CSV. Turn on Apple Health sync to save workouts, weight and measurements there.

## What leaves your phone

- **Speech.** Apple turns it into text, on the phone when supported. Common commands use local rules. Harder ones can use Apple Intelligence on supported devices.
- **Claude or GPT, only if you choose one** in Profile → Voice. With a mainland China App Store account, neither is available, nor is Google sign-in. During a workout, the phone sends the provider the transcript, current workout, plan and exercise list. Outside a workout it asks you first, then sends the transcript, template and plan-day names, and exercise list. It never sends the recording, body measurements, name or account. Your API key stays in this iPhone’s Keychain, out of sync and backups. You see a preview before a long-term plan changes.
- **Finish & share posts to Moments, publicly by default,** with the weight and reps of every set. The watch does the same. On the phone you can switch to friends before you post, or post later to people you pick. Finish only saves.
- **Templates.** Friends can see yours by default, with weights but without notes. You can hide one or all.
- **The server.** Accounts, sync and Moments need one, and you can [run your own](Server/README.md). Google sign-in has been used with real accounts. Sign in with Apple hasn’t been tried with one yet.

Workout calories are estimates. GymGang doesn’t provide medical advice.

## Build

You need Xcode 27 or later.

```sh
python3 Config/generate_project.py
open GymGang.xcodeproj
```

If Xcode asks for the Metal toolchain, run `xcodebuild -downloadComponent MetalToolchain`.

To install it on your own iPhone with a free Apple account:

1. Copy `Config/local.example.json` to `Config/local.json` and fill in `personalTeam`.
2. Replace `com.hebiao.gymgang` in `Config/` and `Shared/WidgetSnapshot.swift` with your own identifier.
3. Pair the phone with Xcode and run `Config/install_phone.sh`. Run it again after seven days, when the signing expires. This build has no sign-in with Apple.
4. The script also installs the watch app. On watchOS 27, pair the watch in Device Hub (Xcode → Open Developer Tool). On watchOS 26 or earlier, connect the iPhone by cable and tap Trust on the watch. Then turn on Developer Mode on the watch. The switch only appears once pairing has started.

Interface text is written in Chinese inside `tr("…")`, with English in the `en.lproj` folders. `python3 Config/strings.py` finds missing and unused translations.

## License

The code is under the [MIT License](LICENSE). The GymGang name and icon (`Design/AppIcon` and the `AppIcon` assets) are not, so use your own if you publish a modified version. The optional fonts in `GymGang/Fonts` are under the SIL Open Font License ([sources](Tools/Fonts/README.md)). The Google logo belongs to Google and appears only on the sign-in button. The WeChat and WeChat Moments logos belong to Tencent and appear only on the share buttons ([sources](Design/WeChat/README.md)).
