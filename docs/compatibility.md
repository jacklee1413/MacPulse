# Sensor support · 机型支持

[English overview](../README.md) · [中文首页](../README.zh-CN.md) · [Contribute](../CONTRIBUTING.md)

| Hardware | Daily readings | Tests |
|---|---|---|
| MacBook Pro, M5 Pro, Mac17,9 · 15 CPU / 16 GPU · macOS 27.2.1 | One machine checked. Temperature, both fan targets and speeds, CPU and GPU active clocks, limit channels returned data. | 40 and 30 minute plans exercised during development. Public package build and menu checked separately. |
| Other Apple silicon models | Unknown until checked. Some fields may be missing. | Only eligible when the engine can verify all inputs, including exactly two fans. |
| Fanless MacBook Air | No fan RPM expected. Other fields unverified. | Disabled. |
| Intel | Outside the arm64 target. | Unsupported. |

目前仅在一台 M5 Pro MacBook Pro 上验证了温度、双风扇读数与目标、CPU 和 GPU 活跃频率及限频通道。其他 Apple 芯片没有完成实机适配。无风扇的 MacBook Air 不应显示风扇转速，不能运行这两项加压测试。当前构建不支持 Intel。

## Interpret the numbers · 怎样读数

- Temperature reflects the hottest accepted internal sensor. A hand on a keyboard cannot calibrate it. Hardware interfaces are undocumented and may change. 温度来自筛选后的芯片测点，不能换算成外壳温度。
- The CPU reader currently checks a specific three-cluster topology. It weights per-core active state time, excluding DOWN and IDLE. Multiple throttle signals can overlap. Per window, their longest asserted duration is a lower bound. The smaller of the window length and the sum is an upper bound. These signals do not specify a thermal cause. CPU 适配检查三簇结构和各档位。只在活跃时间内加权，多路限频同时触发时只显示能核实的时间范围。
- GPU frequency uses verified performance tables and excludes OFF. The separate GPU_CLTM channel counts thermal-management residency, excluding NO_CLTM and OFF. A speed change can also reflect load or scheduling. GPU 轻载降档不会单独计作热降频。
- One segment groups adjacent positive windows. Session totals restart when the app restarts. Missing windows and sleep do not count. 限频事件按相邻非零区间分段，本次累计在重启应用后清零。波形、事件和测试报告采用不同采样周期。
- The source release uses the identifier `org.macpulse.monitor`. Developer builds may use other identifiers. 该版本使用独立本地数据目录，不会迁移其他版本的记录。

## Reproduce locally · 本机检查

Run `python3 -B build.py --compat` twice while awake. It reads model, chip, OS and sensor availability. “reported” only means that a value passed the current checks. It does not prove measurement accuracy or show that a throttle occurred. No app inventory or user identity appears in this summary.

在机器唤醒时执行两次。reported 表示本次读数有效，不能据此确认精度或实际发生限频。unknown 表示尚未读到可信值。n/a 表示没有对应读数。可只分享异常字段。

Reference for the CPU mapping approach · CPU 档位映射参考 [macos-smc notes](https://github.com/sebhildebrandt/macos-smc/blob/main/docs/smc-keys.md).
