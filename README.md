# HeatTrail · 脉温

**English** · [简体中文](README.zh-CN.md) · [Build on your Mac](#start) · [SSD checks](#ssd) · [Field notes](docs/field-notes.md) · [MIT](LICENSE)

[**Download HeatTrail 3.0.10 · Apple silicon ZIP**](https://github.com/jacklee1413/MacPulse/releases/download/v3.0.10/HeatTrail-3.0.10-arm64.zip)

**Apple silicon · macOS 14+ · Not notarized by Apple.** Ad hoc signed. macOS may block first launch. Verify the source before opening.

[**Illustrated guide**](docs/install.md) · [Checksums](https://github.com/jacklee1413/MacPulse/releases/download/v3.0.10/SHA256SUMS.txt) · [Release](https://github.com/jacklee1413/MacPulse/releases/tag/v3.0.10)

**New in 3.0.10** · Click the menu bar readings to check heat, memory pressure, battery, power and SSD status. Open Details for trends or use Optimize to compare readings one or five minutes after a change. The example below uses simulated data.

<img src="assets/dashboard-310-en.png" width="478" alt="HeatTrail 3.0.10 dashboard and temperature history">

HeatTrail is a free, open-source temperature, fan speed and throttling monitor for the menu bar on Apple silicon Macs. When the fans go quiet, you can still look up the temperature spike, the apps using CPU and the fan speeds at the time. Watch CPU and GPU clocks, check for throttling signals and track changes on your internal SSD. All records stay on your Mac.

**3.0.10 · Build 27 · Pre-release** · macOS 14+ · English and Simplified Chinese · Hardware readings checked on one M5 Pro MacBook Pro.

## Which app was busiest when the Mac got hot?

| [Cooling](assets/thermal-en.png) · Review a peak | 24 hours · Check the same minute |
|:---:|:---:|
| [![CPU, GPU and battery temperatures at 15:04:09, simulated](assets/peak-en.png)](assets/peak-en.png) | [![The 24-hour chart with fan speeds and top three apps at the selected peak, simulated](assets/day-en.png)](assets/day-en.png) |

In this **simulated example**, WindowServer leads the live CPU list. Go back to **15:04:09** and Media Player led with **16.1%** of total CPU capacity. The **76.5°C** on the left is the CPU sensor average at that instant. The **82.5°C** on the right is the hottest reading in a separate group of chip sensors.

1. In **Cooling → Zones**, pick **5m** or **30m**. Click **Review** or drag along the graph. The cards at the top stay live. Click the app below the graph to see up to three apps from that sample. Click **Go live** to return.
2. For earlier activity, open **24 hours**, choose **Temperature** or **Total CPU** and click **Peak**. The peaks can occur at different times. Drag or use the arrows to inspect the readings, including fan speeds at that moment.
3. To see when the temperature rose and fell, open [Events → Heat & notes](assets/history-en.png) and expand **Heat**. An app's rank alone cannot tell you what caused the heat.

While running, HeatTrail saves the temperature peak and total CPU peak separately for each minute over a rolling 24 hours. It omits app rankings more than two seconds out of sync. Sleep and missed readings leave gaps.

<a id="ssd"></a>
## A used Mac shows two unsafe shutdowns. Did both happen recently?

Open [**SSD**](assets/ssd-en.png). The first successful reading sets a baseline for the internal drive. HeatTrail checks again on wake and about once a minute while running. Click **Refresh** to take another reading.

| Simulated SMART readings | First reading | Latest | Change |
|---|---:|---:|---:|
| Power-on time | 83 h | 84 h | +1 h |
| Power cycles | 37 | 38 | +1 |
| Unsafe shutdowns | 1 | 2 | **+1** |

One shutdown was already on record. Only **one more** was detected during monitoring.

<details>
<summary>View the SSD panel and the clues for this example</summary>

[![Simulated SSD report with a restart and no matching shutdown marker](assets/ssd-en.png)](assets/ssd-en.png)

</details>

**What needs attention?** Check for a critical SMART warning or media errors first. If the unsafe shutdown count increased, look in the history below the counters to check for restart, shutdown or crash clues between readings. The SSD tab uses **Beijing time (UTC+8)**. Missing logs can leave the cause unclear.

The counters describe the drive. They cannot tell you how often someone turned the Mac on, prove a fault or establish its age. [How HeatTrail handles missing readings, drive changes and older records](docs/compatibility.md#ssd).

<a id="start"></a>
## Check sensor support and build from source (optional)

The app ZIP above needs no development tools. To build from source, you'll need Git, Python 3.9+ and Apple's Command Line Tools with a compatible Swift compiler and SDK. If needed, run `xcode-select --install` first. The repository is named `MacPulse` and the app file is `脉温.app`.

Run these three lines in Terminal. The check reads local sensor availability without installing the app, running a stress test or uploading results.

```sh
git clone https://github.com/jacklee1413/MacPulse.git
cd MacPulse
python3 -B build.py --compat
```

- **Start with `temperature`.** A result of `reported` means a reading came through. If it's `unknown`, keep your Mac awake and try again in Terminal. A dash means the reading is unavailable. Check each temperature channel separately.
- **For the SSD tab**, check `ssd_smart` and `ssd_power_on_hours`. The compatibility check reports availability only. It omits serial numbers, drive identifiers and counters.
- **Check `fan_count` and the fields you care about.** A fanless Mac has no RPM to show and can't run the two load tests. Fan, CPU and GPU readings can be available independently. [Read the field guide](docs/compatibility.md#check).

To build and open the app, continue in the same Terminal window.

```sh
python3 -B build.py --app
open "dist/脉温.app"
```

[![Two-row menu with simulated average CPU, GPU and battery temperatures and RAM usage](assets/menu-en.png)](assets/menu-en.png)

The two rows show CPU and GPU temperature averages on the left, battery temperature and RAM usage on the right. The battery icon shows charge. **Right-click or Control-click** for **Compact · Chip peak**. Click to open the panel. Click outside or press Esc to hide it while monitoring continues. Reopen **脉温** if the menu bar is crowded. Open **Details** and switch languages with **中文** or **EN** in the footer.

<details>
<summary>Build errors, login launch and local data</summary>

- The script builds in a temporary directory and verifies the local ad hoc signature. If you see `dist already exists`, move the existing `dist` folder aside before rebuilding. For `No usable SDK`, check your command line tools and SDK. [Build notes](CONTRIBUTING.md#build-notes--构建说明).
- For optional launch at login, move **脉温.app** to Applications first and enable **At login**. This starts daily monitoring only.
- History, events and reports live in `~/Library/Application Support/org.macpulse.monitor/`. Minute history (`history.sqlite`) and the last 240 events (`events.json`) can include app display names and usage. Neither stores full process paths or command lines. The SSD file (`ssd-shutdowns.json`) contains a drive fingerprint, counters, timestamps, system build and event clues. With trend recording enabled, `trend-days-v1.json` holds up to 14 days of local summaries. Keep these files private. No cloud account, AI subscription or administrator daemon is required.

</details>

## Try it during your usual work

1. **Mark the moment you feel heat.** Under **Cooling → Add note**, select the keyboard, underside or palm rest. This saves the latest sample even below the automatic logging threshold. The chip sensors can't measure case temperature.
2. **Check whether the fans respond.** Compare **Target** and **Actual** for the same fan. If both read 0 RPM, the system requested a stop at that sample. If the target rises but the fan still reads 0, watch the next few updates. A dash means the reading is missing.
3. **Look back after the task ends.** Switch between the 5- and 30-minute temperature graphs in **Cooling**. During continuous sampling, a heat event starts at 75°C and records the peak until the reading drops below 70°C. These are logging thresholds. The last 240 events are saved locally. The 5- and 30-minute graphs stay in memory. Minute history is saved on rollover and on normal exit.

### A slowdown left no temperature event. Where else can I look?

Check **24 hours → Total CPU** first, then open **Events → App usage**. Background apps get a separate entry after about 30 seconds at or above 50% of one CPU core or 2 GB of resident memory. Temperature and app rankings refresh about every five seconds, so brief spikes can be missed. HeatTrail doesn't keep a second-by-second process list or reconstruct activity from before launch.

### Did the slowdown come with throttling?

Look at the CPU and GPU rows and click ⓘ for timing and sampling gaps. Active clock averages update about every two seconds. A lighter workload can also lower the clock speed.

| Reading | How to interpret it |
|---|---|
| CPU limit signal | Power limits can also trigger it. Overlapping signals make **≥** a lower bound on duration. The signal alone can't establish overheating. |
| GPU thermal throttling | A separate counter tracks how long GPU thermal management was active. Measuring lost throughput takes a separate comparison. |
| None / Unknown | **None** means no trigger in the latest valid interval. **Unknown** means no usable reading. |

### Is WindowServer using 40.3% of the whole Mac?

In the [simulated app list](assets/apps-en.png), 100% represents one busy logical core. On a 15-core Mac, WindowServer's estimated share of available CPU time is **40.3% ÷ 15 ≈ 2.7%**. The **18.6%** at the top is measured separately across the whole Mac. Click **Pressure** to see how macOS rates memory demand. [Measurement details](docs/compatibility.md).

## How long did one Mac take to cool down?

I saw 76.6°C on a used Mac and had no complete record of what happened. In a separate 40-minute test on the same M5 Pro, both fans reported motion four seconds after the first nonzero targets I sampled. After ten minutes of cooling, the final minute averaged **39.45°C**, just **0.80°C** above the baseline minute. That's one run on one machine.

[Measurements and steps to repeat](docs/field-notes.md) · [What happened after a 16.8% GPU throughput drop?](docs/field-notes.md#gpu) · [GPU comparison video](https://x.com/JackLee688/status/2133263818897928540) · [First demo](https://x.com/JackLee688/status/2132606528133955901) · [Chinese demo](https://youtube.com/shorts/6E707-jrAjU)

<details>
<summary>Optional 40-minute thermal test and 30-minute GPU comparison</summary>

The [Tests panel](assets/check-en.png) offers two manual tests with local HTML reports in Chinese and CSV data. Both require exactly two readable fans and other preflight checks. You can review everyday heat events without running either test.

Save your work, connect power, open the lid and use a hard, well-ventilated surface. Stay nearby and stop if uncomfortable. A test can't rule out hardware faults. For hardware checks, use [Apple Diagnostics](https://support.apple.com/en-us/102550).

</details>

Missing a reading? [Report your model and the missing field](https://github.com/jacklee1413/MacPulse/issues/new?template=compatibility.md) or [help add support](CONTRIBUTING.md). Please leave out raw logs, serial numbers and desktop screenshots.
