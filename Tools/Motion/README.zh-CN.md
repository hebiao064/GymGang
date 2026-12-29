# 动作示范

[English](README.md) | 简体中文

App 里的动作动画不是视频，是一个 3D 人偶按关键姿势实时画出来的。

| 位置 | 内容 |
|---|---|
| `GymGang/Features/Motion/Library/*Motions.swift` | 每个动作的姿势、器械、机位，按肌群分文件。**改动作只改这里** |
| `Gear.swift` | 常用器械（杠铃、哑铃、训练凳、龙门架、史密斯架……） |
| `Motion.swift` | 时间轴、插值、器械零件 `Prop` |
| `Skeleton.swift` | 骨架尺寸、姿势参数 `Pose / Arm / Leg`、手脚自动够目标点 |
| `Tools/Motion/bake.swift` + `bake.sh` | 生成人体模型 `body.mesh`，改体型时用 |
| `Tools/Motion/preview.sh` | 在 Mac 上把动作画成拼图检查，几秒出图 |
| `Tools/Motion/covers.sh` | 重新生成打包在 App 里的封面图 `covers.pack`（约 6 MB）。动画还没画好时先放它，所以图不会空着 |

**改了动作、器械、身体模型、机位、着色器或人偶的颜色，提交前都要运行一次 `Tools/Motion/covers.sh`**，约一分钟。忘了的话单元测试 `CoverTests` 会报错。

## 坐标和单位

米、度。Y 向上，地面 y = 0，人面朝 +Z，**人的左手边是 +X**。所有左右成对的东西只写左边（x 为正），右边自动镜像；左右不一样时用 `right:` / `rightLeg:`。

身体尺寸：身高约 1.8；髋 0.955（站直时 `Pose` 的第一个参数写 0.94~0.95，留一点微屈）；髋→肩 0.485；大臂 0.30，前臂到握点 0.34，合计 0.64；大腿 0.44，小腿 0.43；脚踝高 0.085。
躯干厚度：背部表面在脊柱线后 0.10，胸前 0.12，臀后 0.13。

## 姿势

`Pose(髋高 y, 髋前后 z, lean:, bend:, neck:, arms:, legs:, …)`

- `lean` 骨盆前倾：0 站立，90 俯卧（头朝 +Z），-90 仰卧（头朝 -Z，脸朝上）。`bend` 脊柱前屈（负数后仰），`side` 向左侧屈，`twist` 向左扭，`turn` 整个人向左转，`tilt` 整个人向左倒（±90 侧躺），`neck` 低头为正，`shrug` 耸肩（米），`reach` 肩胛前伸（米）。
- 肩的位置 = 髋 + 沿躯干方向 0.485。躯干前倾 θ 时：肩 y = 髋y + 0.485·cosθ，肩 z = 髋z + 0.485·sinθ。算手够不够得着时用它。

胳膊两种写法，**同一个动作的几个姿势尽量用同一种**：
- `.joint(raise, plane, twist:, elbow:, roll:)` 关节角度，相对胸廓。raise 0 垂下、90 水平、180 过头；plane 0 往前、90 往侧、180 往后；elbow 弯肘；roll 0 对握、90 掌心向上、-90 掌心向下；twist 大臂外旋。适合弯举、平举、飞鸟这类走弧线的动作。躯干前倾时它跟着躯干转（俯身时手垂向地面要写 raise ≈ lean）。
- `.to(x, y, z, elbow: 肘尖朝向, 握法, in: .world/.chest)` 手握的位置，自动算肘。适合推、拉、握杠铃、握固定把手。握法：`.thumb(.inward)` 正握，`.thumb(.out)` 反握，`.roll(0)` 对握，也可以写任意大拇指方向。
- `.floor(x, z)` 手掌撑地。`open: true` 手张开，否则握拳。

腿三种写法：
- `.plant(x, z, y: 踩的平面高度, turn: 脚尖外八, heel: 踮脚角度)` 脚踩实。
- `.ankle(x, y, z, pitch: 脚尖上翘, turn:, knee: 膝盖朝向)` 指定脚踝位置。
- `.joint(flex, out:, turn:, knee:, ankle:)` 关节角度，相对骨盆。适合悬空的腿。

## 动作

- `Motion.rep(起始, 顶点, props:, yaw:, cover:)` 一上一下。先写起始姿势，再写发力结束的姿势；cover 是缩略图用哪个姿势（0 起始、1 顶点），选最能认出动作的。
- `Motion.alternating(a, b)` 左右交替。`Motion.hold(pose)` 静止支撑。
- `Motion([.init(姿势, move: 到下一个姿势几秒, hold: 停几秒), …], smooth: true)` 多个姿势；smooth 用于跑步、高翻等连续动作。最后一个姿势会走回第一个。
- 机位 `yaw`：0 正面，-90 正侧面（人朝右），-50 默认斜侧面，-130~-140 斜后方（练背、臀、腿后侧用），180 背面。`pitch` 俯视角度，默认 10。选能看清主要发力肌肉和动作幅度的角度，器械不要挡住人。
- 只有 `props` 里不同 `anchor` 的零件会跟着人动：`.hands`（两手连线，杠铃用）、`.grip(.left)`（单手，哑铃用）、`.bone(.shin)`（绑在某根骨头上，如腿屈伸的滚筒）。`.link(a, b)` 是两点之间的绳索或连杆。
- 器械取神似即可，几个方块和圆柱把结构交代清楚，不用画细节。
- 器械自己会动时用 `drive`：`.spin` 转（车轮、跳绳）、`.slide` 传送带（跑带、爬楼机台阶）、`.tilt` 在手里翻（壶铃）。`.track(travel:)` 是会后退的地面标线，给行走、跑步类动作用，travel 要等于一个循环里脚后退的距离，否则看着打滑。
- 幅度很小的动作用 `.closeUp([骨头…], margin:)` 只拍局部；`thumb: false` 时列表缩略图仍画全身。

## 新增一个内置动作

1. `Core/ExerciseCatalog.swift` 加一行，`ExerciseGuideText+*.swift` 加讲解。
2. 在对应的 `Library/*Motions.swift` 加一个 `case`，用 `preview.sh` 看效果，把它报的问题消掉。
3. 运行 `Tools/Motion/covers.sh`，给它生成封面。
4. 单元测试 `MotionTests` 会检查每个动作都有示范、手脚够得着、不穿地、不跳帧、画得出来。

用户自己建的动作没有示范，界面显示肌群图或用户上传的图片。
