#!/bin/bash
# 重新生成人体模型。改了 bake.swift 里的体型或 Skeleton.swift 里的骨架尺寸后运行。
cd "$(dirname "$0")/../.." || exit 1
B=$(mktemp -d)
cp Tools/Motion/bake.swift "$B/main.swift"
xcrun swiftc -O -swift-version 5 -o "$B/bake" "$B/main.swift" LiftLog/Features/Motion/Skeleton.swift LiftLog/Features/Motion/MuscleID.swift || exit 1
"$B/bake" "${1:-LiftLog/Features/Motion/body.mesh}"
rm -r "$B"
