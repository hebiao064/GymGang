# GymGang

[English](README.md)

GymGang 是个在 iPhone 上记训练的 App。卧推用的是 20 公斤的杆，做完说句「每边 20 做了 8 个」，就记上了 60 公斤 × 8 次。

![从左到右是今天的推日、卧推第 3 组、朋友圈广场和「我的」里的日历](Design/Screenshots/screens-zh.png)

不用注册，没网也能练。界面支持中文和英文。**还没上架**，想试试得先[自己编译](#编译)。

## 练到哪一组了？

看第二张图。卧推一共四组，前两组做完了，现在是第三组。要推 75 公斤，20 公斤的杆，每边挂 20、5 和 2.5 公斤各一片。上次推了多少就写在下面。记完这组，锁屏也能看还要歇多久。

不用按顺序练。屏幕下面一排是今天的动作，点哪个就换到哪个，没做完的留着。卧推和三头各做一组后，休息页会问要不要轮着做，点一下，之后就自动来回换。

想多做或少做一组，在重量下面点加减就行。自由训练里，力量动作默认五组，没做的不算。都做完了也不会自己结束，可以接着加动作，也可以结束训练。

不知道今天练什么，可以照着内置计划练，也可以按手头的器材排一个，或者自己写模板。模板里每一组的重量和次数都能不一样，比如 60×10、70×8、80×5。动作库里有 200 多个动作，点进去能看 [3D 示范](Tools/Motion/README.zh-CN.md)。卧推凳有人占着，直接说「把卧推换成俯卧撑」。改错了，说「撤销」。

不方便拿手机时，也能用 Siri、操作按钮或 Apple Watch 记组。想翻以前的训练，在「我的」里点日历上橙色的那天。记录可以备份，也能用 CSV 导入导出。体重、腰围等数据可以同步到 Apple「健康」。

## 哪些东西会发出去？

语音由 Apple 转成文字，设备支持时就在本机转。常用口令靠本机规则就能处理，复杂些的说法可以交给 Apple 智能，需要设备支持。

想一句话改好几处，可以在「我的 → 语音」选 Claude 或 GPT。改长期计划前，会先让你看改前和改后的区别。

API key 只存在这台 iPhone 的钥匙串里，不同步，也不进备份。手机直接把这句话的文字、当前训练、长期计划和动作名单发给所选厂商。录音、身体数据、姓名和账号都不发给它。

**练完点「结束并分享」会发到朋友圈，默认是广场，所有人都能看，点开能看到每组的重量和次数。** 点「结束」或什么都没点就离开，只保存，不会发。也可以只给朋友或指定的人看。训练模板默认给朋友看，带重量、不带备注，可以关掉某一个或全部。账号、同步和朋友圈需要连接服务器，也可以[自己搭](Server/README.zh-CN.md)。还没用真实的 Apple 和 Google 账号试过登录。

训练的热量是估算值，仅供参考，不构成医疗建议。

## 编译

需要 Xcode 27 或更新版本。在仓库根目录生成工程，再用 Xcode 打开。

```sh
python3 Config/generate_project.py
open GymGang.xcodeproj
```

缺少 Metal 工具链时，运行 `xcodebuild -downloadComponent MetalToolchain`。

用免费 Apple 账号装到自己的 iPhone 上：

1. 把 `Config/local.example.json` 复制为 `Config/local.json`，填好 `personalTeam`。
2. 把 `Config/` 和 `Shared/WidgetSnapshot.swift` 里的 `com.hebiao.gymgang` 换成自己的标识符。
3. 用 Xcode 配对手机，运行 `Config/install_phone.sh`。签名 7 天后过期，再跑一次就行。这个版本不含手表 App 和登录功能。

改界面文字时，中文写在 `tr("…")` 里，英文放在各个 `en.lproj` 下。跑一遍 `python3 Config/strings.py` 可以查漏译和没用到的译文。

## 许可证

代码采用 [MIT 许可证](LICENSE)。GymGang 的名字和图标（`Design/AppIcon` 和 `AppIcon` 资源）不在授权范围内。发布修改版时请换成自己的名字和图标。`GymGang/Fonts` 里的可选字体采用 SIL 开源字体许可证，不属于 MIT，出处见 [Tools/Fonts](Tools/Fonts/README.zh-CN.md)。Google 标志归 Google 所有，只用于登录按钮。微信和微信朋友圈标志归腾讯所有，只用于分享入口，出处见 [Design/WeChat](Design/WeChat/README.md)。
