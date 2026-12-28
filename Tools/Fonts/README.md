# Optional fonts

English | [简体中文](README.zh-CN.md)

Besides the default, **Profile → Settings → Font** offers three typefaces. PingFang is the only Simplified Chinese font preinstalled on iPhone. Songti, Kaiti and Yuanti all need a download, so these ship inside the app.

| Option | Files | Based on | Version |
|---|---|---|---|
| Rounded | `GymGangRounded-Regular` / `-Bold` | [ChillRoundF](https://github.com/Warren2060/ChillRound) | 3.200 |
| Serif | `GymGangSerif-Regular` / `-Bold` | [Noto Serif SC](https://github.com/notofonts/noto-cjk) | 2.003 |
| Slanted | `GymGangSlanted-Regular` | [Smiley Sans](https://github.com/atelier-anchor/smiley-sans) | 2.0.1 |

All three are licensed under the SIL OFL 1.1. The full texts are the `OFL-*.txt` files in `GymGang/Fonts`, also shown in the app under **Settings → About → Font Licenses**. Modified fonts can't keep their reserved names, so the files and families are named GymGang.

## Rebuild

```sh
python3 -m venv /tmp/fonts && /tmp/fonts/bin/pip install fonttools
/tmp/fonts/bin/python Tools/Fonts/build.py /tmp/font-cache
```

The script downloads each original from GitHub, checks its hash and writes to `GymGang/Fonts`. If you don't change the script, you get the same files as in the repository.

- Regular weights contain all 6,763 GB2312 characters. Bold weights contain the common half plus characters often used in names. PingFang fills in anything missing.
- All digits have the same width and lines are as tall as the system font's, so timers don't jitter and layouts don't grow.
- The five files total 8.8 MB. Keep the total under 10 MB if you add one.

## In the app

Keep writing `.font(.body)` and `.din(…)`. The switch happens in `GymGang/Core/Typeface.swift`. For text with a fixed size, use `.fixed(…)` rather than `.system(size:)`, which doesn't follow the setting. Shared images are drawn inside `TypeSettings.asShared` and keep the system font.
