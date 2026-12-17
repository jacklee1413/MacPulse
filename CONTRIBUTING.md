# Bring HeatTrail to your Mac · 一起适配你的 Mac

A useful first contribution is a single verified missing field. You do not need to run a stress test. A ChatGPT or Codex account is optional.

最简单的贡献是确认一个读不到的字段。无需加压，也无需注册 AI 服务。

1. Fork the repository. Check your fork out locally, then create a branch with `git switch -c support/my-mac`. 先派生仓库并在本地建分支。
2. Run `python3 -B build.py --compat` twice. Review the output locally. If you prefer, [open a report](https://github.com/jacklee1413/MacPulse/issues/new?template=compatibility.md) and stop here. 运行两次，先查看摘要，愿意的话只上报相关字段。
3. Compare idle and ordinary use under similar conditions. Never infer clock speed from a model name or percent utilization. 空闲与普通使用各看一次，不用型号或占用率猜频率。
4. Test `python3 -B build.py --tests`, then `python3 -B build.py --app` and inspect the menu. Report what was simulated, what ran on hardware and what is still unknown. 逻辑测试和实际硬件测量分别说明。
5. Use a small PR for one mapping. Include a synthetic regression test. Keep access local and read-only. 一个 PR 集中处理一项适配，并补上不含个人数据的回归测试。

## A prompt for Codex or ChatGPT

I used GPT‑6.3 Astra in Codex for this project. If your model picker offers it, select it and paste the prompt below. The workflow also works with other coding assistants. Verify the result on your own hardware.

Open the source directory in Codex or attach only relevant public files in ChatGPT. Review the changes before running them. Never paste passwords, unrelated projects or raw system logs.

> I want to add support for my Apple silicon Mac in HeatTrail (MacPulse repository). Here is my reviewed output from python3 -B build.py --compat. Start by explaining the missing fields. Inspect Compatibility.m, sensors.m, CPUClock.m, GPUClock.m and ClockActivity.swift. For SSD support, inspect SSDDevice.m, SSD.swift, SSDPane.swift and SSDChecks.swift. Use synthetic counters, cover rollbacks and missing fields, and never publish drive fingerprints or personal records. Identify the smallest read-only check that can verify channel names, units and state mapping on this model. Keep unsupported readings unknown. Never infer thermal throttling from low frequency. Do not enable load tests on fanless machines, change fan control, install privileged helpers or upload logs. Add tests for idle, absent counters, invalid time windows and overlapping signals. Run the isolated tests, list all changed files and separate findings from assumptions. Give me a small patch and a bilingual pull request summary.

## 可直接使用的中文提示词

我在 Codex 里用过 GPT‑6.3 Astra。如果模型列表提供该选项，可以选中后粘贴下面的提示词。其他编程助手也可使用这份提示词，最终仍需实机复查。

用 Codex 打开仓库，或在 ChatGPT 中只提供相关开源文件和检查过的摘要。先看补丁，再运行。不要贴密码、其他项目或原始系统日志。

> 我想把脉温 HeatTrail 适配到自己的 Apple 芯片 Mac。下面是我核对过的 python3 -B build.py --compat 摘要。请先解释缺失字段，阅读 Compatibility.m、sensors.m、CPUClock.m、GPUClock.m 和 ClockActivity.swift。适配 SSD 时请查看 SSDDevice.m、SSD.swift、SSDPane.swift 和 SSDChecks.swift，使用模拟计数，覆盖数值回退和字段缺失，勿公开硬盘标识摘要或个人记录。提出最小的只读验证方法，核对当前机型实际通道名、单位和档位映射。无法确认的值保留为未知。不要用低频推断热降频，不要给无风扇机型开启加压，不要改变风扇控制、安装特权服务或上传日志。增加空闲、计数器缺失、采样间隙和多路触发重叠测试。运行隔离验证，列出改动文件，区分实测和推测，给出最小补丁和中英文 PR 说明。

## Build notes · 构建说明

Use `build.py` from the source root. It builds in a temporary directory. `build.sh` is an internal step. The app uses SwiftUI, AppKit, Metal and IOKit. Check the installed command line tools and macOS SDK if the linker cannot read a system stub. A compatible installed SDK may be supplied through `SDKROOT`. Tests do not require private field recordings.

在源码目录运行 `build.py`，它会复制到临时目录再调用内部脚本。链接器无法读取系统文件时，先核对命令行工具和 SDK 版本是否兼容。可通过 `SDKROOT` 指定本机已有的兼容 SDK。默认测试不依赖开发者的原始验机文件。
