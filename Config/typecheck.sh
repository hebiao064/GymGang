#!/bin/bash
# 快速类型检查，不编译、不碰模拟器。
# 用法：Config/typecheck.sh [只显示哪些路径，正则]    环境变量 T=app|widgets|watch|watchwidgets，默认 app
# 最多同时跑 3 个，其余排队，避免占满 CPU。锁由 lockf 管理，进程退出自动释放。
if [ -z "$GYMGANG_LOCKED" ]; then
  export GYMGANG_LOCKED=1
  while true; do
    for i in 1 2 3; do
      /usr/bin/lockf -k -s -t 0 "/tmp/gymgang-typecheck-$i.lock" "$0" "$@"
      code=$?
      [ $code -ne 75 ] && exit $code   # 75 = 锁被占用
    done
    sleep 1
  done
fi
cd "$(dirname "$0")/.." || exit 1
F="${1:-.}"; T="${T:-app}"; X=""
case $T in
  app) D="GymGang Shared"; SDK=iphonesimulator; TR=arm64-apple-ios18.0-simulator;;
  widgets) D="GymGangWidgets Shared"; SDK=iphonesimulator; TR=arm64-apple-ios18.0-simulator; X="-application-extension";;
  watch) D="GymGangWatch Shared"; SDK=watchsimulator; TR=arm64-apple-watchos11.0-simulator;;
  watchwidgets) D="GymGangWatchWidgets Shared"; SDK=watchsimulator; TR=arm64-apple-watchos11.0-simulator; X="-application-extension";;
  *) echo "未知 target：$T"; exit 2;;
esac
O=$(find $D -name '*.swift' -print0 | xargs -0 xcrun --sdk $SDK swiftc -typecheck -wmo -D DEBUG $X -target $TR -swift-version 5 2>&1)
E=$(echo "$O" | grep -E '\.swift:[0-9]+:[0-9]+: (error|warning):' | sort -u)
echo "$E" | grep -E "$F" | head -40
echo "[$T] 匹配 '$F' 的错误: $(echo "$E" | grep -E "$F" | grep -c 'error:')，全部错误: $(echo "$E" | grep -c 'error:')"
[ -z "$E" ] && echo "$O" | grep -i error | head -5
exit 0
