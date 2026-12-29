#!/bin/bash
# 把动作示范画成拼图，顺便检查脚滑、手离开器械、穿模、关节角度等问题，规则和单元测试是同一份（GymGangTests/MotionCheck.swift）。
# 用法：Tools/Motion/preview.sh 输出.png [选项] 动作key或肌群…      例：preview.sh /tmp/a.png -n 3 squat lunge
#   -n 每个动作画几帧（默认 3；一上一下的动作画从起始到顶点，多个姿势的动作铺满整个循环）
#   -c 每行几个动作（默认 2）  -s 每帧边长（默认 220）  -yaw / -pitch 换机位  -dark 1 深色
#   动作写 missing：列出还没有示范的动作
# 环境变量 ONLY="Chest Calf"：只编译这几组，别的组写到一半编译不过也不影响。
#   几组共用的姿势放在这些文件里，用到了要一起写上：Legs（LegRig）、Cardio（Gait）、Shoulder（strict）、Chest（pushUp）。
cd "$(dirname "$0")/../.." || exit 1
M=GymGang/Features/Motion; OUT="$1"; shift
B=$(mktemp -d); trap 'rm -r "$B"' EXIT
cp Tools/Motion/preview.swift "$B/main.swift"
FILES=()
for f in $M/Library/*.swift; do
  n=$(basename "$f" Motions.swift)
  if [ -z "$ONLY" ] || [[ " $ONLY " == *" $n "* ]]; then FILES+=("$f"); else
    fn=$(echo "$n" | sed -E 's/^(.)/\1/' | awk '{print tolower(substr($0,1,1)) substr($0,2)}')
    case $fn in shoulder|trap|forearm|glute) fn=${fn}s;; calf) fn=calves;; esac
    echo "extension MotionLibrary { static func $fn(_ key: String) -> Motion? { nil } }" > "$B/$n.swift"; FILES+=("$B/$n.swift")
  fi
done
xcrun swiftc -Onone -j4 -swift-version 5 -D LAB -module-name preview -o "$B/preview" "$B/main.swift" $M/*.swift "${FILES[@]}" \
  GymGangTests/MotionCheck.swift GymGang/Core/Enums.swift GymGang/Core/ExerciseCatalog.swift Shared/L10n.swift Shared/WidgetSnapshot.swift || exit 1
"$B/preview" -o "$OUT" -shader $M/Motion.metal -mesh $M/body.mesh "$@"
