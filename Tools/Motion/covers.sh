#!/bin/bash
# 重新生成打包在 App 里的封面图 covers.pack：每个动作日间、夜间各一张。约一分钟。
# 改了动作、器械、身体模型、机位、着色器或人偶的颜色后运行；忘了的话单元测试 CoverTests 会报错。
# 用法：Tools/Motion/covers.sh [预览.png]     给了预览，就把所有封面拼成一张图存下来看看
cd "$(dirname "$0")/../.." || exit 1
M=GymGang/Features/Motion
B=$(mktemp -d); trap 'rm -r "$B"' EXIT
# 练到的肌肉用的蓝，日间、夜间，写在 Palette.swift 里
BRAND=$(sed -nE 's/.*static let brand = tone\(0x([0-9A-F]{6}), 0x([0-9A-F]{6}).*/\1 \2/p' Shared/Palette.swift)
[ -n "$BRAND" ] || { echo "在 Shared/Palette.swift 里没找到 brand 的颜色"; exit 1; }
cp Tools/Motion/covers.swift "$B/main.swift"
xcrun swiftc -O -swift-version 5 -o "$B/covers" "$B/main.swift" $M/*.swift $M/Library/*.swift \
  GymGang/Core/Enums.swift GymGang/Core/ExerciseCatalog.swift Shared/L10n.swift Shared/WidgetSnapshot.swift || exit 1
"$B/covers" $M/Motion.metal $M/body.mesh $M/covers.pack $BRAND "$@"
