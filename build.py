"""默认只做隔离编译、签名核验及零负载引擎自检。不会操作正式应用。"""
from pathlib import Path
from tempfile import TemporaryDirectory
import argparse
import os
import shutil
import subprocess

preferred = os.environ.get('SDKROOT') or subprocess.check_output(
    ['/usr/bin/xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip()
root = Path(__file__).resolve().parent
parser = argparse.ArgumentParser()
parser.add_argument("--stage", type=Path, help="仅在私有临时目录中新建交付副本，不安装")
parser.add_argument("--tests", action="store_true", help="额外运行模拟采样、报告和交互逻辑测试")
parser.add_argument("--app", action="store_true", help="Build a local copy in dist/ without installing or overwriting it")
parser.add_argument("--compat", action="store_true", help="Read-only local coverage report, no load test or upload")
args = parser.parse_args()
if args.compat and (args.tests or args.app or args.stage):
    parser.error("Use --compat by itself")
if args.app and args.stage:
    parser.error("Choose --app or --stage")
release = root / "dist"
if args.app:
    if release.is_symlink() or release.exists():
        parser.error("dist already exists. Move that folder before building another copy.")
sources = ["HeatTrail.icns","Bridge.h", "SSDDevice.m", "SSD.swift", "SSDPane.swift", "sensors.m", "GPUClock.m", "CPUClock.m", "ClockActivity.swift", "CheckEngine.m", "Report.swift", "Inspection.swift",
           "Monitor.swift", "Trends.swift", "Status.swift", "Dashboard.swift", "Optimize.swift", "Viewer.swift", "Performance.swift", "MemoryDetail.swift", "ProcessAdvice.swift", "HealthReport.swift", "Alerts.swift", "Language.swift", "Timeline.swift", "HistoryPane.swift", "Pulse.swift", "MenuBar.swift", "build.sh"]
if args.compat:
    sources += ["Compatibility.m"]
if args.tests:
    sources += ["Checks.swift", "AlertChecks.swift", "TrendChecks.swift", "HealthChecks.swift", "SSDChecks.swift"]
if args.stage:
    target = args.stage.absolute()
    if (target.is_symlink() or target.exists() or target.parent.resolve() != target.parent
            or not target.is_relative_to("/private/tmp") or target.parent == Path("/private/tmp")
            or not target.parent.is_dir() or target.parent.stat().st_uid != os.getuid()
            or target.parent.stat().st_mode & 0o077):
        raise SystemExit("交付位置必须是 /private/tmp 本人私有目录内不存在的新目录")
with TemporaryDirectory(prefix="MacPulse-test-", dir="/private/tmp") as tmp:
    # Use the same absolute cache paths as build.sh's $PWD, including on /var symlinks.
    out = Path(tmp).resolve()
    for name in sources:
        shutil.copyfile(root/name, out/name)
    script = (out/"build.sh").read_text()
    if ('out=脉温.app/Contents' not in script or '[ -L 脉温.app ]' not in script
            or '"$PWD/module-cache"' not in script or '/Applications/' in script):
        raise SystemExit("构建脚本已变化，请先复核输出位置。")
    env = dict(os.environ, TMPDIR=str(out), PULSE_BUILD_DIR=str(out), CLANG_MODULE_CACHE_PATH=str(out/"clang-cache"))
    candidates = [Path(preferred)]
    if not os.environ.get("SDKROOT") or str(candidates[0]) == subprocess.check_output(
            ["/usr/bin/xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip():
        # Older linkers may be unable to parse the newest SDK's .tbd stubs.
        fallback = Path("/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk")
        if fallback.is_dir() and fallback not in candidates:
            candidates.append(fallback)
    for candidate in candidates:
        sdk = str(candidate)
        env["SDKROOT"] = sdk
        probe = subprocess.run(["/usr/bin/clang", "-isysroot", sdk, "-arch", "arm64",
            "-x", "objective-c", "-", "-framework", "Foundation", "-o", "probe"],
            input=b"int main(void){return 0;}", cwd=out, env=env, capture_output=True)
        # A successful Foundation link can still leave SwiftUI's @State macro unavailable.
        if not probe.returncode and not args.compat and candidate != candidates[-1]:
            probe = subprocess.run(["/usr/bin/swiftc", "-sdk", sdk, "-target", "arm64-apple-macos14",
                "-module-cache-path", str(out/"sdk-probe-cache"), "-typecheck", "-"],
                input=b"import SwiftUI\nstruct Probe { @State var flag = false }\n",
                cwd=out, env=env, capture_output=True)
        if not probe.returncode:
            break
        if candidate != candidates[-1]:
            print(f"{candidate.name} failed the build check, trying the fallback SDK.", flush=True)
    else:
        raise SystemExit("No usable SDK. Check xcode-select and SDKROOT.\n" + probe.stderr.decode(errors="replace")[:700])
    if not args.compat:
        print("macOS SDK", candidate.name, flush=True)
    def run(*cmd):
        subprocess.run(cmd, cwd=out, env=env, check=True)
    if args.compat:
        run("/usr/bin/clang", "-isysroot", sdk, "-arch", "arm64", "-mmacosx-version-min=14",
            "-O2", "-fobjc-arc", "-DGPU_LIBRARY", "Compatibility.m", "SSDDevice.m", "sensors.m", "GPUClock.m", "CPUClock.m",
            "-framework", "Foundation", "-framework", "IOKit", "-framework", "QuartzCore", "-o", "compat")
        run("./compat")
        raise SystemExit(0)
    run("/bin/bash", "./build.sh")
    app = out/"脉温.app"
    helper = app/"Contents/Helpers/CheckEngine"
    assert not app.is_symlink() and (app/"Contents/MacOS/Pulse").is_file() and helper.is_file()
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(app))
    run(str(helper), "--selftest")
    if args.tests:
        run("/usr/bin/swiftc", "-parse-as-library", "-sdk", sdk,
            "-target", "arm64-apple-macos14", "-module-cache-path", str(out/"module-cache"),
            "-DCHECK", "-import-objc-header", "Bridge.h", "SSD.swift", "SSDPane.swift", "Monitor.swift", "Trends.swift", "Status.swift", "Dashboard.swift", "Optimize.swift", "Viewer.swift", "Performance.swift", "MemoryDetail.swift", "ProcessAdvice.swift", "HealthReport.swift", "Language.swift", "Timeline.swift", "HistoryPane.swift", "ClockActivity.swift", "Report.swift",
            "Inspection.swift", "Pulse.swift", "MenuBar.swift", "Alerts.swift", "Checks.swift", "AlertChecks.swift", "TrendChecks.swift", "HealthChecks.swift", "SSDChecks.swift", "ssd.o", "sensors.o", "gpu.o", "cpu.o",
            "-framework", "IOKit", "-framework", "QuartzCore", "-o", "checks")
        run("./checks")
    if args.app:
        release.mkdir(mode=0o700)
        shutil.copytree(app, release/app.name)
        run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(release/app.name))
        print("Built",release/app.name)
    if args.stage:
        target.mkdir(mode=0o700)
        shutil.copytree(app, target/app.name)
        run("/usr/bin/codesign", "--verify", "--deep", "--strict", str(target/app.name))
        if args.tests:
            shutil.copyfile(out/"checks",target/"checks")
            (target/"checks").chmod(0o700)
        print("新交付副本",target)
    print("隔离编译和签名核验通过。未改动、安装或启动正式应用。")
