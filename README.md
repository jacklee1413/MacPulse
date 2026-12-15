# HeatTrail · 脉温

**Mac temperature, fan speed and throttling monitor**

**English** · [简体中文](README.zh-CN.md) · [Check your Mac and build](#start) · [Field notes](docs/field-notes.md) · [MIT](LICENSE)

**Why did your Mac get hot? Even after the fans go quiet, you can look back at what happened.**

HeatTrail is a free, open-source menu bar monitor for Apple silicon Macs. See CPU and GPU clock speeds and fan RPM live. Look back at the busiest apps, throttling signals and temperature as your Mac cooled down. Your data stays on your Mac. No subscription required.

**2.5.0 · Build from source** · English and Simplified Chinese UI · macOS 14+ · Sensors verified on one M5 Pro MacBook Pro.

| Cooling · Live temperature and fans | 24 hours · Earlier peaks and apps |
|:---:|:---:|
| [![Live temperatures and actual and target fan speeds, simulated](assets/thermal-en.png)](assets/thermal-en.png) | [![One day of thermal peaks and the top three apps by CPU, simulated](assets/day-en.png)](assets/day-en.png) |

In these **simulated readings**, the Mac has cooled to 40.4°C and WindowServer tops the CPU list. At **15:04:09**, when the temperature peaked at **77.1°C**, Media Player was using the most CPU.

HeatTrail leaves fan control to macOS. Click **EN** or **中文** in the footer to switch languages.

## Find the minute your Mac got hot

1. Click the menu bar temperature and open **24 hours**. Choose **Temperature** or **Total CPU**, then **Peak**. The two peaks can occur at different times.
2. Drag across the chart to select a minute, or use the arrows to step between readings. Check temperature, CPU, GPU and fan RPM at the selected peak. Below them, see up to three apps ranked by CPU, with their resident memory.
3. To find when the temperature rose and fell, open [Events → Heat & notes](assets/history-en.png) and expand **Heat**. A busy app is a clue. Its ranking alone cannot establish the cause.

**Coverage** · While running, HeatTrail keeps the hottest sample and the busiest CPU sample in each minute for a rolling 24 hours. App samples taken more than two seconds away are omitted. Sleep and missed readings leave gaps. HeatTrail cannot reconstruct activity it never sampled.

<a id="start"></a>
## Check your Mac before building the app

You'll need Git, Python 3.9+ and Apple's Command Line Tools with a compatible Swift compiler and SDK. If needed, run `xcode-select --install` first. The repository is named `MacPulse` and the app file is `脉温.app`.

Run these three lines in Terminal. The check reads local sensor availability without installing the app, running a stress test or uploading results.

```sh
git clone https://github.com/jacklee1413/MacPulse.git
cd MacPulse
python3 -B build.py --compat
```

- **Start with `temperature`.** A result of `reported` means a reading came through. If it's `unknown`, keep your Mac awake and try again in Terminal. If it stays unknown, the menu bar may show “—°C”.
- **Check `fan_count` and the fields you care about.** A fanless Mac has no RPM to show and can't run the two load tests. Fan, CPU and GPU readings can be available independently. [Read the field guide](docs/compatibility.md#check).

To build and open the app, continue in the same Terminal window.

```sh
python3 -B build.py --app
open "dist/脉温.app"
```

Click the menu bar temperature to open the panel. Click outside or press Esc to hide it. Monitoring continues while the panel is closed. If the menu bar is crowded, open **脉温** again to bring the panel back.

<details>
<summary>Build errors, login launch and local data</summary>

- The script builds in a temporary directory and verifies the local ad hoc signature. If you see `dist already exists`, move the existing `dist` folder aside before rebuilding. For `No usable SDK`, check your command line tools and SDK. [Build notes](CONTRIBUTING.md#build-notes--构建说明).
- For optional launch at login, move **脉温.app** to Applications first and enable **At login**. This starts daily monitoring only.
- History, events and reports live in `~/Library/Application Support/org.macpulse.monitor/`. Minute history (`history.sqlite`) and the last 240 events (`events.json`) can include app display names and usage. Neither stores full process paths or command lines. Keep both files private. No cloud account, AI subscription or administrator daemon is required.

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

In the [simulated app list](assets/apps-en.png), 100% represents one busy logical core. On a 15-core Mac, WindowServer's estimated share of available CPU time is **40.3% ÷ 15 ≈ 2.7%**. The **18.6%** at the top is measured separately across the whole Mac. Click **Memory** to see how macOS rates memory demand. [Measurement details](docs/compatibility.md).

## How long did one Mac take to cool down?

I saw 76.6°C on a used Mac and had no complete record of what happened. In a separate 40-minute test on the same M5 Pro, both fans reported motion four seconds after the first nonzero targets I sampled. After ten minutes of cooling, the final minute averaged **39.45°C**, just **0.80°C** above the baseline minute. That's one run on one machine.

[Measurements and steps to repeat](docs/field-notes.md) · [What happened after a 16.8% GPU throughput drop?](docs/field-notes.md#gpu) · [English clip](https://x.com/JackLee688/status/2132606528133955901) · [Chinese demo](https://youtube.com/shorts/6E707-jrAjU)

<details>
<summary>Optional 40-minute thermal test and 30-minute GPU comparison</summary>

The [Tests panel](assets/check-en.png) offers two manual tests with local HTML reports in Chinese and CSV data. Both require exactly two readable fans and other preflight checks. You can review everyday heat events without running either test.

Save your work, connect power, open the lid and use a hard, well-ventilated surface. Stay nearby and stop if uncomfortable. A test can't rule out hardware faults. For hardware checks, use [Apple Diagnostics](https://support.apple.com/en-us/102550).

</details>

Missing a reading? [Report your model and the missing field](https://github.com/jacklee1413/MacPulse/issues/new?template=compatibility.md) or [help add support](CONTRIBUTING.md). Please leave out raw logs, serial numbers and desktop screenshots.
