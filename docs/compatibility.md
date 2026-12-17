# Sensor support · 机型支持

[English overview](../README.md) · [中文首页](../README.zh-CN.md) · [Contribute](../CONTRIBUTING.md)

| Hardware | Daily readings | Tests |
|---|---|---|
| MacBook Pro, M5 Pro, Mac17,9 · 15 CPU / 16 GPU · macOS 27.2.1 | One machine checked. Temperature, both fan targets and speeds, CPU and GPU active clocks, limit channels returned data. | 40 and 30 minute plans exercised during development. Public package build and menu checked separately. |
| MacBook Pro, M5 Pro, Mac17,9 · macOS 27.3.0 · 2.8.0 | CPU, GPU and battery temperature, both fans, clocks, limit channels, internal SSD SMART and power-on hours reported. | Isolated build, simulated cases and menu interactions checked. No new load test for this release. |
| Other Apple silicon models | Unknown until checked. Some fields may be missing. | Only eligible when the engine can verify all inputs, including exactly two fans. |
| Fanless MacBook Air | No fan RPM expected. Other fields unverified. | Disabled. |
| Intel | Outside the arm64 target. | Unsupported. |

目前仅在一台 M5 Pro MacBook Pro 上验证了温度、双风扇读数与目标、CPU 和 GPU 活跃频率及限频通道。其他 Apple 芯片没有完成实机适配。无风扇的 MacBook Air 不应显示风扇转速，不能运行这两项加压测试。当前构建不支持 Intel。

## Interpret the numbers · 怎样读数

- **Zones** shows CPU, GPU and battery averages. **Chip** and **24 hours → Temperature** use a separate chip sensor group for the maximum. Coverage can differ. The two readings need not move together. The left and right duct readings are internal sensors. Fan numbers do not indicate sides.
- 「分区」显示 CPU、GPU 和电池各自的均温。「综合」和「24 小时 → 温度」取另一组芯片测点的最高值。两组测点范围可能不同。左右风道附近温度来自内部传感器，无法换算成键盘、机壳或出风口气温。风扇编号不代表左右。
- The CPU reader currently checks a specific three-cluster topology. It weights per-core active state time, excluding DOWN and IDLE. Multiple throttle signals can overlap. Per window, their longest asserted duration is a lower bound. The smaller of the window length and the sum is an upper bound. These signals do not specify a thermal cause. CPU 适配检查三簇结构和各档位。只在活跃时间内加权，多路限频同时触发时只显示能核实的时间范围。
- GPU frequency uses verified performance tables and excludes OFF. The separate GPU_CLTM channel counts thermal-management residency, excluding NO_CLTM and OFF. A speed change can also reflect load or scheduling. GPU 轻载降档不会单独计作热降频。
- One segment groups adjacent positive windows. Session totals restart when the app restarts. Missing windows and sleep do not count. 限频事件按相邻非零区间分段，本次累计在重启应用后清零。波形、事件和测试报告采用不同采样周期。
- The source release uses the identifier `org.macpulse.monitor`. Developer builds may use other identifiers. 该版本使用独立本地数据目录，不会迁移其他版本的记录。

<a id="ssd"></a>
## How the SSD check works · SSD 如何判断变化

HeatTrail reads SMART data from a single identifiable internal NVMe device. A missing or ambiguous device leaves the assessment unavailable. Counters are cumulative. A zero can be valid. An unreadable field stays unknown.

脉温只读可唯一识别的内置 NVMe 设备。找不到内置盘或无法唯一识别时暂不判断。有效的零值会保留，缺失的字段显示未知。

| Situation · 情况 | What happens · 处理 |
|---|---|
| First reading or a different drive · 首次读取或换盘 | Start a new baseline. Old totals cannot date past events. 换盘重新建立基准。旧累计值无法还原更早的关机时间。 |
| Older history without hours · 旧记录缺时长 | Compare all three counters from the first complete sample. The shutdown history keeps its earlier baseline, so the two changes may differ. 三项增量共用第一笔完整读数，原关机记录保留更早的基准。两处增量可能不同。 |
| Power cycles rise · 通电次数增加 | Hours can stay on the same step. Cycles alone do not create a shutdown event. 时长可能仍在同一小时刻度，单独增加通电次数不会生成非安全关机事件。 |
| New unsafe shutdowns · 新增非安全关机 | Record the interval and count. If several occurred between reads, their individual times are unknown. 多次增加合并记录，仅能定位到两次读取之间。 |
| Critical warning or media errors · 严重警告或介质错误 | Prioritize the warning, then new or historical media errors. Follow the guidance in **SSD**. 优先显示严重警告，再看新增或历史介质错误。按面板建议复核。 |
| Missing device, lower counter or damaged file · 读盘失败、计数回退或文件损坏 | Preserve the prior record and withhold a current assessment. 保留旧记录，避免把上次读数当作当前结论。 |

**Local data.** The native reader derives a truncated hash from the SSD serial number to recognize the same drive. The app saves the fingerprint, not the raw serial number. Only when the unsafe shutdown count increases does it look for available boot and shutdown markers in system logs and modification times of panic reports. It saves timing clues, not log text, report names or report contents. Missing logs cannot establish a power loss. The SSD tab uses UTC+8 even when the rest of the app shows local time.

**本地数据。** 读取模块用序列号生成截短的哈希值，用于识别同一块盘。记录只保存摘要，原始序列号不落盘。非安全关机计数增加时才查找系统日志中的开关机标记和崩溃报告的修改时间，不保存日志正文、报告文件名或报告内容。缺少关机日志无法证明断电。SSD 页时间固定为北京时间，其余面板按本机时间显示。

## CPU shares and memory pressure · 应用占用和内存压力

Each app combines its processes. **单核 CPU** is the sum of their `ps %cpu` values, where a busy core counts as 100%. **占整机 CPU** divides that sum by the machine’s logical CPU count. It estimates CPU time as a share of capacity, with no adjustment for core speed or power. The top **整机 CPU** card independently measures non-idle ticks between host samples. The sample windows differ, so the columns need not sum to the top card.

应用内多个进程先合并再折算。单核列可超过 100%，占整机列按逻辑核数折算 CPU 时间，不代表性能或功耗。顶部整机 CPU 来自相邻两次系统计数的非空闲比例，采样时段不同，无法用表格精确反推。正数不足 0.1% 时折算列显示小于 0.1%。

The pressure badge reads the [XNU system pressure flag](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/kern_memorystatus_notify.c) through `kern.memorystatus_vm_pressure_level`. A failed read or unfamiliar flag displays unknown. The kernel interface may change. Resident memory can include shared pages more than once. The badge reports a level, not a copy of the Activity Monitor graph.

内存压力来自系统报告的状态，未按已用内存比例猜测。接口不可用或返回未知值时显示「未知」。驻留内存相加可能重复计算共享页。要看趋势，请打开[活动监视器的内存页](https://support.apple.com/zh-cn/guide/activity-monitor/-actmntr1004/mac)。旧事件没有压力字段，保留原有内容。

<a id="check"></a>
## Read the compatibility check · 看懂兼容性检查

In the source folder, run `python3 -B build.py --compat` twice with your Mac awake. The summary includes the model, chip, macOS version and field availability. It omits app names and user identity.

保持 Mac 唤醒，在源码目录运行两次 `python3 -B build.py --compat`。摘要包含机型、芯片、系统版本与各项读取结果，不列出应用名或用户身份。

| Field · 字段 | What to check · 看什么 |
|---|---|
| `temperature` | At least one accepted chip reading. 有可用的芯片测点就可能显示温度，不保证能分开显示 CPU 与 GPU 温度。 |
| `cpu_temperature`, `gpu_temperature`, `battery_temperature` | Independent zone readings. 各分区独立检查，综合温度可读时仍可能有某一区缺测。 |
| `ssd_smart`, `ssd_power_on_hours` | SMART counters and power-on hours checked separately. No drive identifier or counter values are printed. 分开检查内置盘计数和通电时间的可读性。摘要不包含硬盘标识或计数值。 |
| `fan_count` | Check this first. A count of 0 means no fans were reported. If the count is `unknown`, the fan rows may show `n/a` even on a Mac with fans. 先看数量。数量未知时，下面的 n/a 不能证明机器没有风扇。 |
| `fan_1_actual_target`, `fan_2_actual_target` | Each row needs both actual and target RPM. A valid 0 counts. 每只风扇都要同时读到实际与目标转速，0 RPM 也是有效读数。 |
| `cpu_frequency`, `gpu_frequency` | Active clock readings. An idle interval can have no active work. 频率显示空闲时，可在日常工作中复查。 |
| `cpu_limit_signal`, `gpu_thermal_counter` | A readable counter can have zero triggers. 能读取计数器，无法据此判断当时发生了限频。 |

**All fields unknown?** A restricted terminal can hide sensor data. Try the same check in Terminal on the Mac itself, without `sudo`. On the M5 Pro we tested, the restricted run returned unknown for temperature, fan count and both chips' counters. Two local checks returned readings. Other models and OS versions can still lack individual channels.

**几乎全是 unknown？** 受限环境可能读不到传感器。可在 Mac 自带的「终端」里复查，无需 `sudo`。同一台 M5 Pro 在受限环境下读不到温度、风扇数量和两类限频计数，在本机常规环境中连续两次读到这些项目。个别项目持续缺失时，仍需核对机型和系统支持。

`reported` means the sample passed the reader's checks. It says nothing about calibration. `unknown` means the check could not get a usable value. If one field remains unavailable, [share the model, OS and affected field](https://github.com/jacklee1413/MacPulse/issues/new?template=compatibility.md) after reviewing the summary.

`reported` 只表示本次读数通过程序检查，精度另需验证。`unknown` 表示本次未取得可用读数。若某一项持续缺失，可核对后只分享机型、系统版本和缺失字段。

Reference for the CPU mapping approach · CPU 档位映射参考 [macos-smc notes](https://github.com/sebhildebrandt/macos-smc/blob/main/docs/smc-keys.md).
