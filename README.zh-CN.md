<div align="center">

<img src="Design/Screenshots/icon.png" width="80" alt="GymGang 的图标：一只眨着眼、叼着哑铃的黄色拉布拉多">

# GymGang

在 iPhone 和 Apple Watch 上记训练。练完一组，说一句就记上了。

[English](README.md) · 还没上架 · [自己编译](#编译)

<img src="Design/Screenshots/voice-zh.gif" width="270" alt="卧推时点麦克风，说“每边 20 做了 8 个”，记上 60 公斤 × 8 次，开始休息">

**「每边 20 做了 8 个」**<br>
自动加上 20 公斤的杆，记成 60 公斤 × 8 次。<br>
没说“做了”，就只填好下一组。

</div>

## 用起来是这样

<table align="left"><tr><td width="245"><img src="Design/Screenshots/training-zh.gif" width="245" alt="卧推时加重量、加一次，杠铃上的片跟着变，点完成开始休息，再换到上斜哑铃卧推"><br><b>点几下也行</b><br>杠铃上画着该挂哪几片，热身组单独数。想换动作随时换，没做完的留着。</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/template-voice-zh.gif" width="245" alt="说出一个推日模板，动作、组数和重量自己填好，点存好就进了首页的模板列表"><br><b>模板也能说出来</b><br>「新建推日模板，卧推 5 组 60 公斤 8 次，再加上绳索下压」。看过没错，再点「存好」。</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/reorder-zh.gif" width="245" alt="在编辑模板页按住一个动作，往下拖两格，再拖回来"><br><b>拖着换顺序</b><br>按住动作就能拖。每一组的重量和次数都能不一样，比如 60×10、70×8、80×5。</td></tr></table>
<br clear="all">

<table align="left"><tr><td width="245"><img src="Design/Screenshots/exercises-zh.gif" width="245" alt="翻动作库，点开一个动作，用手指转动 3D 人物"><br><b>219 个动作，都有 3D 示范</b><br>左边按部位找。没练过的点开转着看，哪一面都看得到。</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/finish-zh.gif" width="245" alt="做完最后一组，看训练总结，选广场或朋友，点结束并分享，朋友圈里就多了这一条"><br><b>练完看总结</b><br>看看今天练了什么，再选发到广场还是只给朋友。不想发就点「结束」。</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/moments-zh.gif" width="245" alt="在朋友圈里翻朋友的训练，列表里是练了哪些动作，点开一条看每一组"><br><b>看看朋友练了什么</b><br>列表里是练了哪些动作，点开才有每组的重量和次数。喜欢就存为模板。</td></tr></table>
<br clear="all">

<table align="left"><tr><td width="245"><img src="Design/Screenshots/friend-template-zh.gif" width="245" alt="打开朋友的训练模板，存成自己的"><br><b>朋友的模板拿来用</b><br>存成自己的再改，或者直接开练。</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/rest-zh.gif" width="245" alt="做完一组，在灵动岛和锁屏上看休息倒计时"><br><b>锁了屏也看得到休息</b><br>倒计时会跟到锁屏和灵动岛上。</td></tr></table>
<table align="left"><tr><td width="245"><img src="Design/Screenshots/watch-zh.gif" width="245" alt="在手表上转表冠改次数和重量，点完成开始休息，再改刚做完的那一组"><br><b>手表上转一转就行</b><br>转表冠改重量和次数，再点「完成」。在手表上开练，手机同时看得到。不带手机也能练，连上后自动补过去。</td></tr></table>
<br clear="all">

## 还能做这些

- 不用注册，没网也能练。界面有中文和英文，颜色有日间和夜间两套。
- 卧推凳有人占着，说「把卧推换成俯卧撑」。听错了，说「撤销」。
- 用 Siri 或操作按钮也能记组。
- 照着内置计划练，或者按手头的器材排一个。
- 长按另一个动作，就和现在这个组成超级组，自动轮着做；再长按可以取消。
- 加热身组时，会按正式组的重量填好轻一些的重量。
- 从模板开始的训练改了动作、组数或重量，练完可以挑几处更新到模板里。
- 记录可以备份，也能用 CSV 导入导出。打开同步后，训练、体重和腰围等数据会写进 Apple「健康」。

## 哪些东西会发出去

- **说的话**由 Apple 转成文字，设备支持时就在本机转。常用口令靠本机规则处理，复杂些的可以交给 Apple 智能，需要设备支持。
- **Claude 或 GPT，自己选了才会用**，在「我的 → 语音」里；商店地区是中国大陆时没有这两项，也没有 Google 登录。训练中，手机把这句话的文字、当前训练、长期计划和动作名单发给所选厂商。没在训练时先问过你，才发这句话的文字、模板和训练日的名字、动作名单。录音、身体数据、姓名和账号都不发。API key 只存在这台 iPhone 的钥匙串里，不同步，也不进备份。改长期计划前，会先让你看改前和改后的区别。
- **点「结束并分享」会发到朋友圈，默认所有人都能看**，点开能看到每组的重量和次数。手表上也一样。在手机上可以先改成只给朋友看，也可以以后再发给指定的人。点「结束」只保存，不会发。
- **训练模板**默认给朋友看，带重量、不带备注。可以关掉某一个，也可以全关。
- **账号、同步和朋友圈**需要连接服务器，可以[自己搭](Server/README.zh-CN.md)。Google 登录已经有真实账号用过，Apple 登录还没用真实账号试过。

训练的热量是估算值，仅供参考，不构成医疗建议。

## 编译

需要 Xcode 27 或更新版本。

```sh
python3 Config/generate_project.py
open GymGang.xcodeproj
```

缺少 Metal 工具链时，运行 `xcodebuild -downloadComponent MetalToolchain`。

用免费 Apple 账号装到自己的 iPhone 上：

1. 把 `Config/local.example.json` 复制为 `Config/local.json`，填好 `personalTeam`。
2. 把 `Config/` 和 `Shared/WidgetSnapshot.swift` 里的 `com.hebiao.gymgang` 换成自己的标识符。
3. 用 Xcode 配对手机，运行 `Config/install_phone.sh`。签名 7 天后过期，再跑一次就行。这个版本不含 Apple 登录。
4. 同一个脚本会把手表 App 一起装上。watchOS 27 在 Device Hub（Xcode → Open Developer Tool）里配对；watchOS 26 或更早，用数据线把手机接到电脑，在手表上点「信任」。然后在手表上打开开发者模式，这一项开始配对后才会出现。

界面文字用中文写在 `tr("…")` 里，英文放在各个 `en.lproj` 下。跑一遍 `python3 Config/strings.py` 可以查漏译和没用到的译文。

## 许可证

代码采用 [MIT 许可证](LICENSE)。GymGang 的名字和图标（`Design/AppIcon` 和 `AppIcon` 资源）不在授权范围内，发布修改版时请换成自己的。`GymGang/Fonts` 里的可选字体采用 SIL 开源字体许可证（[出处](Tools/Fonts/README.zh-CN.md)）。Google 标志归 Google 所有，只用于登录按钮。微信和微信朋友圈标志归腾讯所有，只用于分享入口（[出处](Design/WeChat/README.md)）。
