# GymGang

[简体中文](README.zh-CN.md)

GymGang is an iPhone workout log. With a 45 lb bar, say “45 each side, did 8” and it logs 135 lb for 8 reps. Without “did” or “done”, it only fills in the next set. If the weight and reps are already right on screen, just tap Done.

![Today’s push workout, the third set of bench press, the public feed and the training calendar in Profile](Design/Screenshots/screens-en.png)

You can train offline without an account. The app is in English and Simplified Chinese, with day and night colors that follow your phone. It’s **not on the App Store yet**. [Build it in Xcode](#build).

## At the bench

The second screen shows 165 lb. With a 45 lb bar, that’s a 45 and a 15 on each side. You can see what you lifted last time, change the weight or reps, then tap Done. The rest timer follows you to the Lock Screen.

You don’t have to go in order. Today’s exercises sit in a row near the bottom. Tap one to switch, and unfinished sets wait for you. After a set each of bench and triceps, the rest screen offers to alternate them. Accept once and it switches back and forth for you.

You choose how much − and + change the weight. Tap the weight, or the number between the two buttons. Lifts you load on both sides, like bench, start at 10 lb. Cables and dumbbells start at 5 lb. Each exercise keeps its own step, with pounds and kilograms remembered separately.

Add or drop a set right under the weight. In a free workout, each strength exercise starts with five sets, and sets you don’t do aren’t counted. When everything is done, GymGang waits for you to add another exercise or end the workout.

Start with a built-in plan, make one for the equipment you have or write your own template. You can also say it: “new push day template, bench press 5 sets of 8 at 135 pounds, then lateral raises.” Nothing is saved until you check the list and tap Save. Each set in a template can have its own weight and reps, like 135×10, 155×8, 175×5. If an exercise is new to you, open its [3D demo](Tools/Motion/README.md). If the bench is taken, try “swap bench for push-ups.” Say “undo” to take back a change. If you add an exercise or change sets or weight during a workout you started from a template, the app asks once at the end whether to update the template. You can update just some of the changes.

You can also log sets from Siri, the Action button or [Apple Watch](#on-your-wrist). Tap an orange day on the Profile calendar to revisit a workout. You can back up your log, move it in or out as CSV and sync measurements such as weight and waist size with Apple Health.

## On your wrist

![On Apple Watch: turn the crown to change reps and weight, complete the set, rest, then fix the set you just did](Design/Screenshots/watch-en.gif)

Start a workout on the phone and the watch shows the set you’re on. The crown changes whichever box has the blue outline. Tap the other box to switch. Tap Done to start resting. If you logged the last set wrong, tap the green line to fix it.

You can also leave the phone behind and start a free workout on the watch. It keeps the log and sends it over when the phone is back in range. Tap Finish & share and the phone posts it to Moments. Tap Finish, save only and nothing is posted.

![Left to right: picking up the phone’s workout, logging a set, resting between sets, and the summary at the end](Design/Screenshots/watch-screens-en.png)

## What leaves your phone

Apple transcribes speech on the phone when supported. Common commands use local rules. More complex requests can use Apple Intelligence on supported devices.

Under **Profile → Voice**, you can choose Claude or GPT to handle several changes at once. You’ll see a preview before a long-term plan changes.

Your API key stays in this iPhone’s Keychain, excluded from sync and backups. During a workout, the phone sends the transcript, current workout, plan and exercise list directly to the provider. Outside a workout, it sends the transcript, the names of your templates and plan days, and the exercise list, and only after you agree. It leaves out the recording, body measurements, name and account details.

**Finish & share posts the workout to Moments, publicly by default,** including the weight and reps of every set. The same goes for the watch. If you tap Finish, or leave without tapping either, it’s only saved. You can also share with friends or pick individual people. Friends can also see your workout templates by default, with weights but without notes. You can hide one template or all of them. Accounts, sync and Moments connect to a server. You can also [host your own](Server/README.md). Sign-in with real Apple and Google accounts is still untested.

Workout calories are estimates. GymGang doesn’t provide medical advice.

## Build

Use Xcode 27 or later. Generate the project from the repository root.

```sh
python3 Config/generate_project.py
open GymGang.xcodeproj
```

If Xcode asks for the Metal toolchain, run `xcodebuild -downloadComponent MetalToolchain`.

To run on your own iPhone with a free Apple account, copy `Config/local.example.json` to `Config/local.json` and fill in `personalTeam`. Replace `com.hebiao.gymgang` in `Config/` and `Shared/WidgetSnapshot.swift` with your own identifier. Pair the phone with Xcode, then run `Config/install_phone.sh`. If you have an Apple Watch, the same script also installs the watch app. On watchOS 27, pair the watch in Device Hub (Xcode → Open Developer Tool). On watchOS 26 or earlier, connect the iPhone by cable and tap Trust on the watch. Then turn on Developer Mode on the watch, which only appears once pairing has started. Repeat after seven days to renew signing. This build omits sign-in with Apple.

Editing the interface? Chinese strings go in `tr("…")`, English translations in `en.lproj`. Run `python3 Config/strings.py` to check them.

## License

The code is under the [MIT License](LICENSE). The GymGang name and icon (`Design/AppIcon` and the `AppIcon` assets) are excluded. Use your own name and icon if you publish a modified version. The optional fonts in `GymGang/Fonts` are under the SIL Open Font License, not MIT. See [Tools/Fonts](Tools/Fonts/README.md) for their sources. Google owns the Google logo, used only on the sign-in button. Tencent owns the WeChat and WeChat Moments logos, used only on the share buttons. See [Design/WeChat](Design/WeChat/README.md) for their sources.
