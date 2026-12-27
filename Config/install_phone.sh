#!/bin/bash
# 把 App 装到连着这台电脑的 iPhone 上（免费个人团队签名，7 天后过期，再运行一次即可，记录会保留）
# 用法：Config/install_phone.sh [设备 ID]
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${GYMGANG_BUILD:-$HOME/Library/Developer/Xcode/DerivedData/GymGang-Local}"
mkdir -p "$OUT"
DEVICE="${1:-}"
if [ -z "$DEVICE" ]; then
  xcrun devicectl list devices --json-output "$OUT/devices.json" >/dev/null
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
python3 Config/generate_project.py --local
echo "正在编译…"
if ! xcodebuild build -project GymGang-Local.xcodeproj -scheme LiftLog -configuration Release -destination "id=$DEVICE" \
     -derivedDataPath "$OUT" -allowProvisioningUpdates -allowProvisioningDeviceRegistration > "$OUT/build.log" 2>&1; then
  grep -E "error:|requires|Developer Mode" "$OUT/build.log" | sort -u | head -20
  echo "编译失败，完整记录在 $OUT/build.log"; exit 1
fi
echo "正在安装…"
xcrun devicectl device install app --device "$DEVICE" "$OUT/Build/Products/Release-iphoneos/LiftLog.app"
xcrun devicectl device process launch --device "$DEVICE" com.hebiao.gymgang.local || echo "已装好。第一次要先在手机「设置 → 通用 → VPN 与设备管理」里信任开发者，再打开 App。"
