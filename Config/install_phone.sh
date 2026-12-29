#!/bin/bash
# 把 App 装到连着这台电脑的 iPhone 上，手表 App 跟着一起装（免费个人团队签名，7 天后过期，再运行一次即可，记录会保留）
# 用法：Config/install_phone.sh [手机的设备 ID]    加 --no-watch 只装手机，手表上的 App 会被系统删掉
# 手表连得上就直接装到手表。连不上也照样把手表 App 装在手机里：手机里要是没有它，系统会把手表上的那份删掉，
# 还没传回手机的训练也会一起没了。所以只有手表 App 签不了名时，才改装不带手表的版本。
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${GYMGANG_BUILD:-$HOME/Library/Developer/Xcode/DerivedData/GymGang-Local}"
APP="$OUT/Build/Products/Release-iphoneos/GymGang.app"
WATCH_APP="$APP/Watch/GymGangWatch.app"
mkdir -p "$OUT"
DEVICE="" WITH_WATCH=1 WATCH_FAILED=""
for a in "$@"; do if [ "$a" = "--no-watch" ]; then WITH_WATCH=""; else DEVICE="$a"; fi; done

xcrun devicectl list devices --json-output "$OUT/devices.json" >/dev/null
if [ -z "$DEVICE" ]; then
  DEVICE=$(python3 - "$OUT/devices.json" <<'P'
import json, sys
found = [d for d in json.load(open(sys.argv[1]))["result"]["devices"]
         if d["hardwareProperties"].get("deviceType") == "iPhone" and d["hardwareProperties"].get("reality") == "physical"
         and d["connectionProperties"].get("pairingState") == "paired"]
online = [d for d in found if d["connectionProperties"].get("tunnelState") != "unavailable"]
if found and not online: sys.exit("手机已配对，但现在连不上。请解锁手机并保持亮屏，和这台电脑连同一个 Wi-Fi，关掉 VPN，再试一次。")
found = online
if len(found) == 1: print(found[0]["hardwareProperties"]["udid"])
elif found: sys.exit("找到多台 iPhone，请把设备 ID 写在命令后面：\n" + "\n".join(f'{d["hardwareProperties"]["udid"]}  {d["deviceProperties"].get("name", "")}' for d in found))
else: sys.exit("没有找到 iPhone。请用数据线连接、解锁手机，并点「信任此电脑」。")
P
)
fi
# 和电脑配对过、现在连得上的手表。没有或有好几块时为空，不影响装手机
WATCH=""
if [ -n "$WITH_WATCH" ]; then
  WATCH=$(python3 - "$OUT/devices.json" <<'P'
import json, sys
found = [d for d in json.load(open(sys.argv[1]))["result"]["devices"]
         if d["hardwareProperties"].get("platform") == "watchOS" and d["hardwareProperties"].get("reality") == "physical"
         and d["connectionProperties"].get("pairingState") == "paired" and d["connectionProperties"].get("tunnelState") != "unavailable"]
if len(found) == 1: print(found[0]["hardwareProperties"]["udid"])
P
)
fi

# 编译一个 scheme 到一台设备：build <scheme> <设备 ID> <记录文件>
build() {
  xcodebuild build -project GymGang-Local.xcodeproj -scheme "$1" -configuration Release -destination "id=$2" \
    -derivedDataPath "$OUT" -allowProvisioningUpdates -allowProvisioningDeviceRegistration > "$OUT/$3" 2>&1
}
explain() {
  grep -E "error:|requires|Developer Mode" "$OUT/$1" | sort -u | head -20 || true
  echo "完整记录在 $OUT/$1"
}
# 是不是手表 App 签名的问题，而不是代码编译不过
is_watch_signing() {
  grep -E "error:.*(GymGangWatch|watchkitapp)" "$OUT/$1" | grep -qiE "provision|signing|profile|register|App ID|bundle identifier|maximum|team"
}

if [ -n "$WITH_WATCH" ]; then
  python3 Config/generate_project.py --local
  if [ -n "$WATCH" ]; then
    # 先单独编一次手表：Xcode 只会登记编译时指定的那台设备，签名里没有这块手表就装不上去
    echo "正在登记手表、编译手表 App…"
    if ! build GymGangWatch "$WATCH" watch.log; then
      explain watch.log
      echo "手表这次装不了，先继续装手机。"
      WATCH="" WATCH_FAILED=1
    fi
  fi
  echo "正在编译…"
  if ! build GymGang "$DEVICE" build.log; then
    explain build.log
    if is_watch_signing build.log; then
      echo "手表 App 签不了名，改装不带手表的版本。手表上如果有旧的 GymGang，系统会把它删掉，签名好了再运行一次就能装回来。"
      WITH_WATCH="" WATCH=""
    else echo "编译失败"; exit 1; fi
  fi
fi
if [ -z "$WITH_WATCH" ]; then
  python3 Config/generate_project.py --local --no-watch
  echo "正在编译（不带手表）…"
  # 上一次编译带的手表 App 可能还留在里面
  rm -rf "$APP/Watch"
  if ! build GymGang "$DEVICE" build.log; then explain build.log; echo "编译失败"; exit 1; fi
fi

echo "正在安装到手机…"
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --device "$DEVICE" com.hebiao.gymgang.local || echo "已装好。第一次要先在手机「设置 → 通用 → VPN 与设备管理」里信任开发者，再打开 App。"

if [ -n "$WATCH" ]; then
  echo "正在安装到手表，可能要几分钟…"
  if xcrun devicectl device install app --device "$WATCH" "$WATCH_APP"; then echo "手表也装好了。"
  else echo "手机装好了，手表没装上。请让手表解锁戴着、和电脑连同一个 Wi-Fi，再运行一次；或在手机的「Watch」App 最下面，点 GymGang 旁边的「安装」。"; fi
elif [ -n "$WATCH_FAILED" ]; then
  echo "手机装好了，手表没装上，原因见上面。"
elif [ -n "$WITH_WATCH" ]; then
  echo "没看到连得上的手表，只装了手机。手表上原来的 GymGang 还在；要更新，就让手表解锁戴着、和电脑连同一个 Wi-Fi，再运行一次。"
fi

# 签名哪天到期。手机和手表各有各的，谁先到期谁先打不开
python3 - "$APP" "$WATCH_APP" <<'P' || true
import datetime, pathlib, plistlib, subprocess, sys
for name, app in zip(("手机", "手表"), sys.argv[1:]):
    profile = pathlib.Path(app, "embedded.mobileprovision")
    if not profile.exists(): continue
    text = subprocess.run(["security", "cms", "-D", "-i", profile], capture_output=True).stdout
    end = plistlib.loads(text)["ExpirationDate"].replace(tzinfo=datetime.timezone.utc).astimezone()
    print(f"{name}签名到期：{end:%Y-%m-%d %H:%M}")
P
