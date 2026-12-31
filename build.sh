#!/bin/bash
set -eu
cd "$(dirname "$0")"
# 应用只在验证工具创建的临时目录中生成，项目内不留第二个应用入口。
if [[ "${PULSE_BUILD_DIR:-}" != "$(pwd -P)" || "$(pwd -P)" != /private/tmp/MacPulse-test-* ]]; then
    echo "请用 python3 -IB build.py 校验；生成应用请加 --app。" >&2
    exit 1
fi
export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
if [ -e 脉温.app ] || [ -L 脉温.app ] || [ -e sensors.o ] || [ -L sensors.o ] || [ -e gpu.o ] || [ -L gpu.o ] || [ -e cpu.o ] || [ -L cpu.o ] || [ -e ssd.o ] || [ -L ssd.o ]; then
    echo "构建只允许在空白的隔离副本中进行，请用 python3 -B build.py" >&2
    exit 1
fi
out=脉温.app/Contents
mkdir -p "$out/MacOS" "$out/Helpers" "$out/Resources"
cp HeatTrail.icns "$out/Resources/"
cat > "$out/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Pulse</string>
<key>CFBundleIdentifier</key><string>org.macpulse.monitor</string>
<key>CFBundleName</key><string>脉温</string>
<key>CFBundleDisplayName</key><string>脉温 HeatTrail</string>
<key>CFBundleIconFile</key><string>HeatTrail.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>CFBundleShortVersionString</key><string>3.0.10</string>
<key>CFBundleVersion</key><string>27</string>
</dict></plist>
PLIST
clang -isysroot "$SDKROOT" -arch arm64 -mmacosx-version-min=14 -O2 -fobjc-arc -c sensors.m -o sensors.o
clang -isysroot "$SDKROOT" -arch arm64 -mmacosx-version-min=14 -O2 -fobjc-arc -c SSDDevice.m -o ssd.o
clang -isysroot "$SDKROOT" -arch arm64 -mmacosx-version-min=14 -O2 -fobjc-arc -DGPU_LIBRARY -c GPUClock.m -o gpu.o
clang -isysroot "$SDKROOT" -arch arm64 -mmacosx-version-min=14 -O2 -fobjc-arc -c CPUClock.m -o cpu.o
clang -isysroot "$SDKROOT" -arch arm64 -mmacosx-version-min=14 -O2 -fobjc-arc CheckEngine.m sensors.o \
    -framework Foundation -framework IOKit -framework Metal -framework QuartzCore -framework CoreGraphics -o "$out/Helpers/CheckEngine"
codesign --force --sign - "$out/Helpers/CheckEngine"
swiftc -parse-as-library -sdk "$SDKROOT" -target arm64-apple-macos14 -module-cache-path "$PWD/module-cache" \
    -O -import-objc-header Bridge.h SSD.swift SSDPane.swift Monitor.swift Status.swift Dashboard.swift Optimize.swift Viewer.swift Performance.swift MemoryDetail.swift ProcessAdvice.swift HealthReport.swift Trends.swift Alerts.swift Language.swift Timeline.swift HistoryPane.swift ClockActivity.swift Report.swift Inspection.swift Pulse.swift MenuBar.swift ssd.o sensors.o gpu.o cpu.o \
    -framework IOKit -framework QuartzCore -o "$out/MacOS/Pulse"
codesign --force --sign - 脉温.app
