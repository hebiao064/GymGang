# GymGang

<img src="Design/AppIcon/icon-E.png" width="96" alt="GymGang 图标">

原生 iOS 健身记录 App：3D 动作示范、训练计划、语音记组、朋友圈、小组件和 Apple Watch。训练不用登录，没有网络也能用，支持中英文切换。

[English](README.md) | 简体中文

![截图](Design/Screenshots/screens-zh.png)

## 功能

- **训练**：一次只显示一组，按实际的杠铃片画出这一组的重量，加减一下就行；磅和公斤一点就换。还有超级组、休息倒计时（支持实时活动）、模板、历史、个人纪录和估算 1RM
- **语音**：每一页都有话筒，可以说「开始推日」「上次卧推多少」。训练时在锁屏、操作按钮、Siri 或 App 里说「每边 20 做了 8 个」「四组都是 60 公斤 10 个」就能记下，杠铃杆和杠铃片的重量自动加好。还可以说「加深蹲，4 组 8 个」「把卧推换成俯卧撑」「休息改成两分钟」：常用说法靠规则，其他的由手机自带的大模型判断（需要支持 Apple 智能），说完就直接改，几秒内点一下或者说一声就能撤销。手机支持时在本机转成文字
- **用 Claude 或 GPT 听懂（可选）**：默认由 Apple 本机判断，免费、不联网。在「我的 → 语音」里可以换成 Claude 或 GPT 的某个型号，填自己的 API key，只存在手机钥匙串里。之后一句话能说好几件事，说不清时会反问，也能改长期计划，改之前先看改前改后。选型号的地方列出了各型号在同样 120 句测试句上的成绩。型号都在一张清单里：`GymGang/Features/Voice/VoiceModels.swift`
- **动作**：200 多个内置动作，每个都有用 Metal 实时绘制的 3D 示范、肌群图和文字讲解
- **计划**：内置训练计划，也可以按目标和器材生成
- **朋友圈**：练完默认发到广场（设置里能关），也可以只给朋友看、选人看或不发；能赞、评论、提醒谁看，扫码加朋友，也能生成图片发到微信。需要登录和服务器
- **身体数据**：体重、围度和进度照片，可以连接 Apple「健康」。饮食记录默认不显示，在设置里打开
- **小组件和 Apple Watch**：桌面和锁屏小组件、手表 App 和表盘组件
- **你的数据**：CSV 导入导出、备份，也可以自己架服务器同步

## 编译

需要 Xcode 27 或更新版本。Xcode 工程由脚本生成，不在仓库里：

```sh
python3 Config/generate_project.py
open GymGang.xcodeproj
```

如果 Xcode 提示缺少 Metal 工具链，运行 `xcodebuild -downloadComponent MetalToolchain`。

**用免费 Apple 账号装到自己的 iPhone**

1. 把 `Config/local.example.json` 复制成 `Config/local.json`，填上 `personalTeam`。
2. 把 `Config/` 和 `Shared/WidgetSnapshot.swift` 里的 `com.hebiao.gymgang` 换成你自己的编号。
3. 手机和 Xcode 配对后，运行 `Config/install_phone.sh`。

免费签名 7 天后过期，再运行一次脚本即可。这个版本不含手表 App 和登录。

## 目录

| 位置 | 内容 |
|---|---|
| `GymGang/` | iPhone App（SwiftUI、SwiftData） |
| `GymGangWidgets/`、`GymGangWatch/`、`GymGangWatchWidgets/` | 小组件、手表 App、表盘组件 |
| `Shared/` | 各部分共用的代码和译文 |
| `Server/` | 可选的账号、同步和朋友圈服务器（Node、SQLite），见[说明](Server/README.zh-CN.md) |
| `Tools/Motion/` | 3D 示范的原理和添加方法，见[说明](Tools/Motion/README.zh-CN.md) |
| `Config/` | 工程生成、译文检查、安装脚本 |

源文字是中文，写在 `tr("…")` 里，英文译文在各个 `en.lproj`。改过文字后运行 `python3 Config/strings.py`，它会列出漏译和没人用的译文。

## 现状

早期版本，还没有上架。账号、同步和朋友圈的服务器只在本机测试过，真实的 Apple 和 Google 登录还没测过。

营养和热量数值是估算，仅供参考，不构成医疗建议。

## 许可证

代码使用 [MIT 许可证](LICENSE)。GymGang 的名字和图标（`Design/AppIcon` 和 `AppIcon` 资源）不在授权范围内，发布修改版请换成自己的。Google 标志归 Google 所有，只用于登录按钮。
