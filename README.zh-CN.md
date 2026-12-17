# 脉温 HeatTrail

[English](README.md) · **简体中文** · [从源码构建](#start) · [查看 SSD](#ssd) · [实测数据](docs/field-notes.md) · [MIT 许可](LICENSE)

<a href="https://github.com/jacklee1413/MacPulse/releases/download/v2.8.0/HeatTrail-2.8.0-arm64.zip"><img src="assets/install/download-zh.png" width="326" alt="下载脉温 2.8.0 · ZIP"></a>

**Apple 芯片 · macOS 14+ · 未经 Apple 公证。** 仅有临时签名，首次打开可能受阻。请先确认来源可信。

[**图文安装指南**](docs/install.zh-CN.md) · [下载 30 秒安装视频](https://github.com/jacklee1413/MacPulse/releases/download/v2.8.0/HeatTrail-2.8.0-install-zh.mp4) · [校验值](https://github.com/jacklee1413/MacPulse/releases/download/v2.8.0/SHA256SUMS.txt) · [Release](https://github.com/jacklee1413/MacPulse/releases/tag/v2.8.0)

[![脉温 2.8.0 模拟界面。回看升温时占用最高的应用，核对内置 SSD 的非安全关机增量。](assets/hero-zh.png)](assets/hero-zh.png)

脉温是一款免费的开源 Mac 温度、风扇与降频监测工具，在 Apple 芯片 Mac 的菜单栏运行。风扇安静下来后，你还能查到发热时的温度、应用占用和风扇转速。平时可以看 CPU、GPU 频率与限频信号，也能跟踪内置 SSD 的变化。记录保存在本机，无需订阅。

**2.8.0 预发布版 · 构建 13** · macOS 14 及以上 · 中英文界面 · 目前仅在一台 M5 Pro MacBook Pro 上验证过硬件读数。

## Mac 刚才发烫，哪个应用最忙？

| [散热](assets/thermal.png) · 回看峰值 | 24 小时 · 对照同一分钟 |
|:---:|:---:|
| [![模拟数据，回看 15 点 04 分 09 秒的 CPU、GPU 和电池温度](assets/peak.png)](assets/peak.png) | [![模拟数据，查看峰值时刻的风扇转速和 CPU 占用前三名](assets/day.png)](assets/day.png) |

看这组**模拟数据**。当前 CPU 占用最高的是 WindowServer，回到 **15:04:09**，排第一的却是视频播放器，占整机 CPU 的 **16.1%**。左图的 **76.5°C** 是当时的 CPU 分区均温，右图的 **82.5°C** 来自另一组芯片测点，取其中最高值。

1. 在「散热 → 分区」选 5 分或 30 分，点「回看」或拖动曲线。顶部卡片继续显示实时值。点曲线下的应用可看当时 CPU 占用前三名，点「返回实时」结束回看。
2. 想查更早的情况，打开「24 小时」。选「温度」或「整机 CPU」，再点「最高」。两种峰值可能出现在不同时刻。拖动图表或点左右按钮，查看当时的读数和风扇转速。
3. 想知道何时升温、何时回落，打开[「记录 → 散热与体感」](assets/history.png)，展开「温度」。应用排名是排查线索，单凭排名无法确定热源。

脉温从启动时开始记录，每分钟分别保留温度和整机 CPU 的峰值样本，滚动保存 24 小时。应用采样与传感器采样相差超过 2 秒时不附排名。休眠和缺测时段留空。

<a id="ssd"></a>
## 二手 Mac 的 SSD 显示两次非安全关机，都是最近发生的吗？

打开[「SSD」](assets/ssd.png)。第一次成功读取会为内置盘建立监测基准。脉温会在唤醒后和运行期间约每分钟再读一次，也可以点「重新读取」。

| SMART 模拟读数 | 首次读取 | 最近读取 | 较起点变化 |
|---|---:|---:|---:|
| 通电时间 | 83 小时 | 84 小时 | +1 小时 |
| 通电次数 | 37 次 | 38 次 | +1 次 |
| 非安全关机 | 1 次 | 2 次 | **+1 次** |

首次读取时已经有 1 次非安全关机，监测期间只发现**新增 1 次**。

<details>
<summary>展开看这组模拟数据在 SSD 页里的记录和原因提示</summary>

[![SSD 模拟界面，发现开机记录，未找到对应关机标记](assets/ssd.png)](assets/ssd.png)

</details>

**哪些情况值得关注？** 优先看 SMART 严重警告和介质错误。若非安全关机增加，再看下方记录，核对两次读数之间有没有开机、关机或崩溃线索。SSD 页统一使用**北京时间（UTC+8）**。日志可能缺失，无法据此确定每次关机的原因。

这些累计值反映硬盘的使用情况。通电次数和 Mac 开机次数没有一一对应关系，单靠次数与时长的比例无法判断故障或机龄。[了解缺测、换盘和旧记录的处理方式](docs/compatibility.md#ssd)

<a id="start"></a>
## 从源码构建和检查机型（可选）

需要 Git、Python 3.9 或以上，以及带兼容 Swift 编译器和 SDK 的 Apple 命令行工具。缺少命令行工具时可先运行 `xcode-select --install`。直接安装上方的 ZIP 应用包无需开发工具。源码仓库目录叫 `MacPulse`。

在终端运行下面三行。检查只读取本机信息，不安装应用、不加压、不上传。

```sh
git clone https://github.com/jacklee1413/MacPulse.git
cd MacPulse
python3 -B build.py --compat
```

- **先看 `temperature`**。`reported` 表示这次读到了温度。若显示 `unknown`，保持 Mac 唤醒，在本机终端再查一次。「—」表示缺少有效读数，各分区温度需要分开检查。
- **要看 SSD**，请检查 `ssd_smart` 和 `ssd_power_on_hours`。兼容性摘要只显示字段是否可读，省略硬盘序列号、标识和具体计数。
- **再看 `fan_count`**。无风扇机型没有转速，两项加压测试也不可用。CPU、GPU 和风扇分别检查，可单独查看有读数的项目。[对照每个字段](docs/compatibility.md#check)

在同一终端继续构建并打开应用。

```sh
python3 -B build.py --app
open "dist/脉温.app"
```

[![双行菜单栏模拟读数，CPU 和 GPU 均温、电池温度与内存使用率](assets/menu.png)](assets/menu.png)

双行菜单栏左侧是 CPU、GPU 均温，右侧是电池温度和内存使用率。电池图标的填充代表电量。**右键或按住 Control 点按**可切换到「精简 · 芯片最高温」。单击展开，点外面或按 Esc 收起，后台继续记录。菜单栏放不下时重新打开「脉温」即可。点底部的「EN」或「中文」切换语言。

<details>
<summary>构建失败、登录自启和数据位置</summary>

- 构建脚本在临时目录编译并核验本地临时签名。若提示 `dist already exists`，请先保留并移开原有 `dist` 目录。若提示 `No usable SDK`，请检查命令行工具和 SDK。[构建说明](CONTRIBUTING.md#build-notes--构建说明)
- 需要登录自启时，先将「脉温.app」放到“应用程序”，再勾选「登录自启」。登录时只启动日常监测。
- 历史、事件和报告位于 `~/Library/Application Support/org.macpulse.monitor/`。`history.sqlite` 保存分钟历史，`events.json` 独立保留最近 240 条事件。两者可能包含应用显示名和占用情况，不记录完整进程路径或命令行。`ssd-shutdowns.json` 包含硬盘标识摘要、计数、时间、系统构建号和事件线索。请勿公开上传这些原件。无需云账户、AI 订阅或常驻管理员服务。

</details>

## 下次发热时，先照常工作

1. **感到烫就记一下。** 在「散热 → 标记体感」选择键盘区、底壳中上部或掌托。即使没到自动记录的温度，也能留下当时的采样。芯片测点无法测出外壳温度。
2. **看风扇有没有跟上。** 在「散热」里对照同一只风扇的「目标」和「实际」。如果两项都是 0，说明采样时系统目标为停转。目标已升高、实际仍为 0 时，继续看接下来几次刷新。「—」表示读数缺失。
3. **停下任务再回看。** 在「散热」切换 5 分钟或 30 分钟曲线。连续采样时，最高测点达到 75°C 开始记录本段峰值，低于 70°C 时记下回落时间。这两个数只是记录条件。本机保留最近 240 条事件，5 分钟和 30 分钟曲线只在内存中保留。分钟历史按分钟写入，正常退出时保存当前分钟。

### 卡了一下，找不到温度记录怎么办？

先在「24 小时」选「整机 CPU」查峰值，再点「记录 → 应用占用」。非前台应用连续约 30 秒达到单核 CPU 50% 或驻留内存 2 GB 时，会单独留下记录。温度和应用排名约每 5 秒更新，短暂的尖峰可能漏掉。脉温不保存每一秒的进程清单，也无法补查启动前的活动。

### 感觉变慢，怎么查有没有降频？

看顶部 CPU 和 GPU 两行，再点 ⓘ 看采样时长和缺口。活跃均频约每两秒更新，轻载时频率降低也很常见。

| 看到的读数 | 怎样理解 |
|---|---|
| CPU 限频信号 | 触发原因可能包括功耗限制。多路信号可能重叠，≥ 表示时长下限，不能仅凭它判断过热。 |
| GPU 热降频 | 单独统计 GPU 热管理介入的时长。持续多久和任务慢了多少需要分开看。 |
| 未见 / 未知 | 「未见」指本次有效采样内没有触发。「未知」指没有可用读数。 |

### WindowServer 显示 40.3%，占了整台 Mac 四成吗？

[应用页的模拟示例](assets/apps.png)按一个逻辑核满载为 100% 计算。15 核机器上，**40.3% ÷ 15 ≈ 2.7%**，这是它占整机 CPU 时间的估算值。顶部 **18.6%** 是系统另行统计的整机使用率。想判断内存是否吃紧，点「内存压力」看系统状态。[计算方法和限制](docs/compatibility.md)

## 实测一次，停载后多久能凉下来？

我买了台二手 Mac，看到过 76.6°C，却没留下当时的完整记录。后来在同一台 M5 Pro 上另做了 40 分钟测试。从第一次读到非零目标转速算起，4 秒后两只风扇都测到了转速。停载 10 分钟，最后一分钟均温为 **39.45°C**，比基线末分钟高 **0.80°C**。这只是一次单机观察。

[完整测量与复查步骤](docs/field-notes.md) · [首次 GPU 吞吐量下降 16.8%，复测发现了什么](docs/field-notes.md#gpu) · [GPU 复测短片](https://youtube.com/shorts/oMxqs86hHfo) · [首版中文演示](https://youtube.com/shorts/6E707-jrAjU) · [英文演示](https://x.com/JackLee688/status/2132606528133955901)

<details>
<summary>可选的 40 分钟散热测试与 30 分钟 GPU 对照</summary>

[验机面板](assets/check.png)提供两项手动测试，生成本地中文 HTML 报告和 CSV 数据。两项都要求恰好两只可读的风扇，并通过其他预检。日常回看无需加压。

加压前请保存工作、接电、开盖，把 Mac 放在坚硬通风的桌面上。请在旁观察，出现不适及时停止。一次测试不能排除硬件故障。需要排查硬件时可运行 [Apple 诊断](https://support.apple.com/zh-cn/102550)。

</details>

有读数一直缺失？欢迎[反馈机型和缺失字段](https://github.com/jacklee1413/MacPulse/issues/new?template=compatibility.md)或[参与适配](CONTRIBUTING.md)。请勿附上完整日志、序列号或桌面截图。
