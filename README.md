# MacPulse · 脉温

**A menu bar thermal monitor for Apple silicon Macs.** Watch temperatures, check what the fans actually do and measure how quickly your Mac cools down.

English · [简体中文](README.zh-CN.md) · [Model support](docs/compatibility.md) · [Port it with Codex](CONTRIBUTING.md) · [MIT](LICENSE)

![MacPulse 2.4 on macOS, with a Chinese-language demo of fan RPM, chip sensors and CPU and GPU clocks](assets/hero-en.png)

## My used Mac hit 76.6°C. Should I return it?

I had a few days left to decide. The keyboard felt warm. A menu bar number told me how hot one chip sensor was, but it couldn't tell me whether the fans were keeping up. I used [GPT‑6.3 Astra](https://openai.com/index/introducing-gpt-6-3-astra/) in OpenAI Codex to build MacPulse to see what happened **before, during and after a workload**.

On one M5 Pro, both fans started within four seconds of the first nonzero target I sampled. After ten minutes of recovery, the final minute averaged **39.45°C**, just **0.80°C above baseline**. One observation on one laptop. Your Mac may behave differently.

[See the measurements, caveats and how to repeat the comparison](docs/field-notes.md)

## What did GPT‑6.3 Astra help me test?

A mixed workload lost **16.8%** of its throughput from the first minute to the last. My first log had no hardware frequency data. I worked with Codex to separate time on the GPU from other delays, check actual clocks in a second run and bring live frequency estimates into the menu.

The retest showed **9.73 seconds** of thermal-management activity in ten mixed-load minutes. The earlier slowdown did not repeat. [Read the two-run comparison](docs/field-notes.md#gpu) · [Watch the first demo in Chinese](https://youtube.com/shorts/6E707-jrAjU) · [English launch clip](https://x.com/JackLee688/status/2132606528133955901)

MacPulse runs locally. Using the app does not require an AI subscription.

## Does WindowServer use 40% of my Mac?

In the 2.4 demo, WindowServer shows **40.3% of one core**. On a 15-core Mac that is **about 2.7% of total CPU capacity**. The top card reads **18.6%** across all apps and system activity. The **218 MB** in the last column is resident memory.

Click **内存压力** (memory pressure) for advice. The badge reads **正常** (normal), **偏高** (elevated), **紧张** (critical) or **未知** (unavailable). The screenshots use simulated data. [See the app list](assets/apps.png) · [How this is measured](docs/compatibility.md)

## Try it

MacPulse 2.4.2 is a **source release** with a Simplified Chinese interface. The English guide below explains the controls. It targets macOS 14+ on arm64. Sensor support has been verified on **one M5 Pro MacBook Pro**. Check your model before relying on a reading.

**New in 2.4.2** · Hovering over the menu bar temperature no longer opens a tooltip. Click the temperature to see details. Click outside the panel, switch apps, press Esc or click the temperature again to dismiss it. The temperature keeps updating. If a test confirmation is open, choose an option first.

You need Git, Python 3.9+ and Apple's Command Line Tools with a compatible Swift compiler and SDK. Run `xcode-select --install` if you need the tools. Then run these commands in Terminal.

```sh
git clone https://github.com/jacklee1413/MacPulse.git
cd MacPulse
python3 -B build.py --app
open "dist/脉温.app"
```

The script builds in a temporary directory and verifies the local ad hoc signature. It never overwrites an existing `dist` directory. Move that folder aside before rebuilding. For optional login launch, move the app to your Applications folder first and enable **登录自启**. No administrator daemon, cloud account or API key is required.

### Four things to check

| Panel | What to look for |
|---|---|
| 散热 · Cooling | Click the menu bar temperature. Compare actual **实测** and requested **目标** fan RPM. Check thermal state, temperatures and the trend after stopping work. |
| 应用 · Apps | Read one-core CPU, estimated share of total CPU capacity and resident memory side by side. Click the top CPU app to include the foreground app in the list. |
| 记录 · Events | Open an event for its duration, temperatures and nearby fan readings. A nearby app alert alone cannot identify the heat source. |
| 验机 · Tests | Optional 40-minute thermal run and 30-minute GPU comparison. The reports are local HTML and CSV files. **Start with normal use.** |

<details>
<summary>See all four panels with simulated readings</summary>

| Cooling | Apps |
|---|---|
| ![Cooling demo](assets/thermal.png) | ![App list demo](assets/apps.png) |
| **Events** | **Tests** |
| ![Event history demo](assets/history.png) | ![Test selection demo](assets/check.png) |

</details>

CPU and GPU frequencies are weighted averages over active time, updated about every two seconds. Idle downclocking alone creates no alert. CPU trigger signals may overlap, so **≥** marks a lower bound. The ⓘ button shows the range. CPU signals alone cannot establish thermal throttling. GPU thermal time uses a separate counter. **—** or **未知** means unavailable. [How the counters work](docs/compatibility.md)

**Before any load test** save work, connect power, open the lid and use a hard, well-ventilated surface. Stay nearby and stop if uncomfortable. Tests require two readable fans and other preflight checks. Fanless models are excluded. The app never sets fan speeds. It cannot certify a used Mac, measure keyboard temperature or replace [Apple Diagnostics](https://support.apple.com/en-us/102550).

## Does it work on your Mac?

```sh
python3 -B build.py --compat
```

This runs a short read-only check without a stress test. Review the output, then [report your model](https://github.com/jacklee1413/MacPulse/issues/new?template=compatibility.md) if you want to help. The app keeps recent events and reports in `~/Library/Application Support/org.macpulse.monitor/`. Events can include app names. Please keep raw logs and full desktop captures private. Nothing is uploaded automatically.

Found it useful? **Star MacPulse** so you can find it again. If your Mac shows a blank field, a [compatibility report or a tested change](CONTRIBUTING.md) helps the next person with that model.
