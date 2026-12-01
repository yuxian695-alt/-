#!/bin/bash
# 在 iPad 模拟器里用示例模式把 App 跑起来，每一页竖屏、横屏各截一张。
# 横屏：模拟器没有命令可以转屏，App 带 -landscape 时会把界面按横屏排好、转 90° 画出来（见 Demo.swift），
# 截完再用 sips 把图片转回来。
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/shots"
mkdir -p "$out"
brew list xcodegen >/dev/null 2>&1 || brew install xcodegen
cd "$root/ci"
xcodegen generate --spec project.yml
read -r udid name < <(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
c = [(rt, x) for rt, l in d.items() if "iOS" in rt for x in l if "iPad Pro 11" in x["name"]]
c = c or [(rt, x) for rt, l in d.items() if "iOS" in rt for x in l if "iPad" in x["name"]]
c.sort(key=lambda t: t[0])
rt, x = c[-1]
print(x["udid"], x["name"] + " / " + rt.split(".")[-1])')
echo "模拟器：$name ($udid)"
set +e
xcodebuild build -project ClassInterpreterDemo.xcodeproj -scheme ClassInterpreter \
  -destination "id=$udid" -derivedDataPath "$root/ci/dd" CODE_SIGNING_ALLOWED=NO 2>&1 \
  | grep -E "error:|warning:|BUILD (SUCCEEDED|FAILED)" | sort -u
status=${PIPESTATUS[0]}
set -e
[ "$status" = 0 ] || exit "$status"
app=$(find "$root/ci/dd/Build/Products" -name "ClassInterpreter.app" -maxdepth 2 | head -1)
xcrun simctl boot "$udid" || true
xcrun simctl bootstatus "$udid" -b
xcrun simctl ui "$udid" appearance dark || true
xcrun simctl status_bar "$udid" override --time "10:41" --batteryState charged --batteryLevel 100 --wifiBars 3 || true
xcrun simctl install "$udid" "$app"
bid=com.xiaobawang.ClassInterpreter

# 先按平时的方式（不带示例数据）打开，确认首页检查跑完以后 App 还活着
xcrun simctl launch "$udid" "$bid"
sleep 20
if pgrep -f "ClassInterpreter.app/ClassInterpreter" >/dev/null; then echo "正常启动：20 秒后仍在运行"; else echo "正常启动：App 已退出"; fi
xcrun simctl io "$udid" screenshot "$out/0-first-launch.png"
for f in $(find ~/Library/Logs/DiagnosticReports -iname "*ClassInterpreter*" 2>/dev/null | head -3); do
  echo "== 崩溃报告 $f"; head -80 "$f"
done

shoot() {   # shoot 文件名 启动参数…
  local name=$1; shift
  xcrun simctl terminate "$udid" "$bid" >/dev/null 2>&1 || true
  xcrun simctl launch "$udid" "$bid" "$@"
  sleep 12
  xcrun simctl io "$udid" screenshot "$out/$name.png"
  if ! pgrep -f "ClassInterpreter.app/ClassInterpreter" >/dev/null; then echo "!! $name：App 没在运行（可能崩了）"; fi
}

shoot 1-home              -demo home
shoot 2-live              -demo live
shoot 3-detail            -demo detail
shoot 4-remote            -demo remote
shoot 5-course            -demo course
shoot 6-start             -demo start
shoot 7-settings          -demo settings
shoot 8-live-landscape    -demo live   -landscape YES
shoot 9-home-landscape    -demo home   -landscape YES
shoot 10-detail-landscape -demo detail -landscape YES
shoot 11-remote-landscape -demo remote -landscape YES
shoot 12-course-landscape -demo course -landscape YES

# 横屏的几张是转着画的：转回来
for f in "$out"/*-landscape.png; do sips -r 270 "$f" >/dev/null; done
ls -la "$out"

for f in $(find ~/Library/Logs/DiagnosticReports -iname "*ClassInterpreter*" 2>/dev/null | head -3); do
  echo "== 崩溃报告 $f"; head -120 "$f"
done

# 截图也打进日志（压成 JPEG 的 base64），方便不能下载附件时取图
for f in "$out"/*.png; do
  n=$(basename "$f" .png)
  sips -s format jpeg -s formatOptions 75 -Z 1400 "$f" --out "/tmp/$n.jpg" >/dev/null
  echo "=====BEGIN $n.jpg"; base64 -i "/tmp/$n.jpg" | fold -w 76; echo "=====END $n.jpg"
done
