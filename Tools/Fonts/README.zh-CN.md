# 可选的字体

[English](README.md) | 简体中文

「我的 → 设置 → 字体」里除了默认，还有三种。iPhone 自带的简体中文只有苹方，宋体、楷体、圆体都要联网另外下载，所以把字体放进 App。

| 选项 | 文件 | 来自 | 版本 |
|---|---|---|---|
| 圆体 | `GymGangRounded-Regular` / `-Bold` | [ChillRoundF 寒蝉全圆体](https://github.com/Warren2060/ChillRound) | 3.200 |
| 宋体 | `GymGangSerif-Regular` / `-Bold` | [Noto Serif SC](https://github.com/notofonts/noto-cjk) | 2.003 |
| 斜体 | `GymGangSlanted-Regular` | [得意黑 Smiley Sans](https://github.com/atelier-anchor/smiley-sans) | 2.0.1 |

三种都按 SIL OFL 1.1 授权，许可证全文是 `GymGang/Fonts` 里的 `OFL-*.txt`，App 里在「设置 → 关于 → 字体许可证」。改过的字体不能再用原来的名字，所以文件和家族名都改成了 GymGang 开头。

## 重做

```sh
python3 -m venv /tmp/fonts && /tmp/fonts/bin/pip install fonttools
/tmp/fonts/bin/python Tools/Fonts/build.py /tmp/font-cache
```

脚本从各自的 GitHub 下载原字体，核对校验值，再写进 `GymGang/Fonts`。不改脚本的话，重做出来的文件和仓库里的一样。

- 常规体带全部 GB2312 汉字（6763 个），粗体带一级字库和常见人名用字。没有的字由系统的苹方补上。
- 数字都一样宽，行高和系统字体相同，换字体不会让计时晃动，也不会撑高界面。
- 五个文件一共 8.8 MB。加字体前先看总大小，不要超过 10 MB。

## App 里怎么用

页面里照常写 `.font(.body)`、`.din(…)`，换字体都在 `GymGang/Core/Typeface.swift` 里。写死大小的文字用 `.fixed(…)`，不要用 `.system(size:)`，后者不跟着换。分享出去的图用 `TypeSettings.asShared` 画，保持系统字体。
