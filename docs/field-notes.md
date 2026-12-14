# A hot keyboard and a short return window · 退货期里的散热测试

[English](../README.md) · [中文](../README.zh-CN.md)

The first 76.6°C came from an earlier menu reading. The app had no complete fan and load history for that moment. I could not say which app caused it. The next step was a controlled test on the same M5 Pro.

最早的 76.6°C 来自一次日常提醒，当时没有完整的负载和风扇记录。下面是同一台 M5 Pro **另外一次** 40 分钟测试的摘要。两次测量不能拼成一条记录。

| Observation · 观察点 | Measurement · 结果 |
|---|---|
| First 5 min, last-minute mean · 基线末分钟均温 | 38.65°C |
| First nonzero target · 首次采到非零目标 | 2,317 / 2,502 RPM |
| 4 s after the request · 4 秒后实测 | 2,437 / 2,630 RPM |
| 6 s after the request · 6 秒后实测 | 2,320 / 2,503 RPM |
| At 7 min · 第 7 分钟 | 76.83°C hottest sensor · 61.40°C median · 41.53% whole CPU · thermal state nominal |
| Highest measurement · 全程最高测点 | 93.30°C |
| Workload stops · 停止计算 | 30 min |
| Last 60 s of recovery · 停载后最后一分钟均温 | 39.45°C |
| Difference between the two means · 两段均温差 | +0.80°C |

The test sampled 1,201 times, roughly every two seconds. It ran on external power with five minutes of baseline, five minutes of moderate CPU load, ten minutes of heavier CPU work, ten minutes of mixed load and ten minutes of recovery. Both means use the last 30 samples of their phase. I did not measure case or room temperature or eliminate all background tasks. This is a single-machine case study. These values are **not** pass/fail thresholds.

全程接电，分为 5 分钟基线、5 分钟中等 CPU 负载、10 分钟较高 CPU 负载、10 分钟 CPU 和 GPU 混合负载、10 分钟停载降温。约 2 秒一次，共 1,201 次。两段均温分别取阶段最后 30 个样本。未测室温或外壳温度，未完全排除后台任务，不能拿这些数字给另一台机器划合格线。

## Try the idea without a stress test · 不加压也能观察

1. Give the Mac a quiet few minutes. Note power mode, external displays and the trend. 先让 Mac 安静几分钟，记录供电状态、外接显示器和温度趋势。
2. Do one familiar task. If fan targets rise, compare requested and measured speeds. 正常做一次熟悉的工作。如果目标转速上升，观察实测是否跟随。
3. Stop that task and compare the trend over the next ten minutes. Repeat under similar conditions if necessary. 停下任务，看接下来十分钟的变化，必要时用相似条件复测。
4. Persistent unexpected shutdowns or abnormal fan behaviour warrant a professional check. 如果反复意外关机或风扇表现异常，及时联系卖家或 Apple 支持，不要因为一次测试延误退换。

<a id="gpu"></a>
## Did GPU performance fall by 16.8%? · GPU 慢了 16.8%，是热降频吗？

In the first 40-minute run, mixed-load throughput went from 1,038.7 to 863.7 batches/s. That log did not contain GPU frequency. Using GPT‑6.3 Astra in Codex, I added timing and compared a later 30-minute run with a separate hardware clock trace. The screen stayed on in the later test. The tests used different workload controls, so compare the **first and last minute within each run**. A difference between runs cannot establish the cause of the original change.

首次 40 分钟测试里，混合阶段每秒完成批次从 1,038.7 降至 863.7，未直接记录 GPU 频率。后来在 Codex 里用 GPT‑6.3 Astra 完善计时，另做屏幕常亮的 30 分钟复测，用系统工具交叉核对频率。两轮负载控制不同，只在各自轮次内比较首末分钟。

| 10 min mixed / 混合阶段 | First minute / 首分钟 | Last minute / 末分钟 |
|---|---:|---:|
| Original throughput / 首轮批次每秒 | 1,038.7 | 863.7 |
| Retest throughput / 复测批次每秒 | 782.7 | 779.4 |
| Retest GPU active clock / 复测硬件活跃均频 | 1,004.0 MHz | 1,008.6 MHz |

During the retest the thermal counter registered 9.73 s out of 600 s, spread across multiple windows. The throughput change was −0.42%. That covers this workload and this machine only. Neither run determines the cause of the first slowdown or rules out intermittent faults.

复测的混合阶段持续 600 秒，GPU 热管理档位分散在多个采样区间内，合计 9.73 秒。复测首末分钟处理速度变化为 −0.42%。这些数字不能解释首轮下降的全部原因，也不能排除间歇性故障。
