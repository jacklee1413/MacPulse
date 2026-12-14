# 脉温 · MacPulse

**为 Apple 芯片 Mac 做的菜单栏散热监测工具。** 打开温度，看风扇有没有跟上、CPU 和 GPU 在什么频率运行，以及停下工作后多久能凉下来。

[English](README.md) · 简体中文 · [机型支持](docs/compatibility.md) · [用 Codex 参与适配](CONTRIBUTING.md) · [MIT 许可](LICENSE)

![脉温 2.4 演示界面，显示芯片测点、双风扇、频率和限频记录](assets/hero-zh.png)

## 二手 Mac 跑到 76.6°C，我该退吗？

退货期只剩几天，键盘摸着发热，菜单栏显示 76.6°C。我担心风扇没转，也担心机器扛不住持续工作。单看这个温度，回答不了这些问题。我用 OpenAI Codex 和 [GPT‑6.3 Astra](https://openai.com/index/introducing-gpt-6-3-astra/) 一起开发脉温，把**开始工作、持续负载、停止计算**连起来看。

在我这台 M5 Pro 上，第一次采到非零目标转速后，4 秒后两个风扇都有实测转速。停载 10 分钟，最后一分钟均温 **39.45°C**，比基线末分钟高 **0.80°C**。这只代表这一台、这一次的表现。

[这次验机看到了什么，怎样在自己的电脑上复查](docs/field-notes.md)

## 我和 GPT‑6.3 Astra 怎样追查那 16.8%

混合负载最后一分钟，GPU 每秒完成的批次比第一分钟少了 **16.8%**。当时还没有硬件频率记录。我和 Codex 一起把 GPU 实际执行时间与其他耗时分开，再用系统频率做对照，最后把活跃均频和限频计时放进菜单栏。

复测的 10 分钟混合负载里，记录到 **9.73 秒**热管理介入。之前的速度下降没有重现。[看两轮测试的区别](docs/field-notes.md#gpu) · [中文演示](https://youtube.com/shorts/6E707-jrAjU) · [英文演示](https://x.com/JackLee688/status/2132606528133955901)

脉温在本机运行，使用它无需订阅 AI 服务。

## WindowServer 显示 40.3%，整台 Mac 就用了四成吗？

看 2.4 版的示例。WindowServer 的 **40.3%** 按单核计算。在 15 核 Mac 上，折合约占整机 CPU 的 **2.7%**。顶部的 **18.6%** 才是全部应用和系统合计的 CPU 使用率。最右侧的 **218 MB** 是这个进程的驻留内存。

点顶部「内存压力」看系统状态和建议。正常、偏高、紧张分别标色，读不到时显示未知。配图使用模拟数据。[查看应用排名](assets/apps.png) · [了解计算方法](docs/compatibility.md)

## 从源码运行

2.4 是源码发布版，界面为简体中文。构建目标是 macOS 14 及以上的 Apple 芯片 Mac。硬件读数目前只在**一台 M5 Pro MacBook Pro** 上验证过。其他机型请先检查支持情况。

需要 Git、Python 3.9 或以上，以及带兼容 Swift 编译器与 SDK 的 Apple 命令行工具。未安装时在终端执行 `xcode-select --install`，安装完成后运行以下命令。

```sh
git clone https://github.com/jacklee1413/MacPulse.git
cd MacPulse
python3 -B build.py --app
open "dist/脉温.app"
```

脚本在独立临时目录构建并核验本地临时签名。已有 `dist` 目录时会停止，请先把该目录移到别处。需要开机自启时，先将应用放到“应用程序”，再勾选「登录自启」。日常使用无需管理员常驻服务、云账户或 API 密钥。

## 先看四个地方

| 页面 | 建议看什么 |
|---|---|
| 散热 | 点击菜单栏温度。分别看风扇目标和实测转速、系统热状态，再看停载后温度曲线。 |
| 应用 | 对照单核 CPU、占整机 CPU 和驻留内存。点上方「CPU 占用最高」可查看包含前台应用的完整排名。 |
| 记录 | 展开事件可看限频时长、测点温度和附近的风扇数据。提醒与高温同时出现不能直接确定热源。 |
| 验机 | 提供 40 分钟散热测试和 30 分钟 GPU 对照。报告以 HTML 和 CSV 保存在本机。建议从日常工作开始观察。 |

<details>
<summary>展开四页实机界面预览，图中使用模拟数据</summary>

| 散热 | 应用 |
|---|---|
| ![散热演示](assets/thermal.png) | ![应用演示](assets/apps.png) |
| **记录** | **验机** |
| ![记录演示](assets/history.png) | ![验机演示](assets/check.png) |

</details>

CPU 和 GPU 约每两秒刷新一次活跃均频。轻载变频不会单独触发警报。多路 CPU 限频信号可能重叠，**≥** 表示下限，点击 ⓘ 查看时长范围。CPU 信号不能单独证明过热，GPU 热管理使用独立计数。**—** 或 **未知** 表示读数不可用。[查看采样方法](docs/compatibility.md)

**加压前请保存工作，接好电源，开盖放在坚硬通风的桌面上。** 测试期间请在旁观察，出现不适及时停止。两项测试均要求可读的双风扇和其他预检条件，无风扇机型不开放加压。脉温不接管风扇，不测键盘表面温度，不能保证二手机无故障。需要硬件排查时请运行 [Apple 诊断](https://support.apple.com/zh-cn/102550)。

## 你的 Mac 能读到哪些数据？

```sh
python3 -B build.py --compat
```

这个短检查只读取本机支持情况，不跑压力测试、不自动上传。检查并删掉不想公开的字段后，可以[提交机型反馈](https://github.com/jacklee1413/MacPulse/issues/new?template=compatibility.md)。事件和报告保存在 `~/Library/Application Support/org.macpulse.monitor/`，其中可能含应用名。请保留原始记录在本机，避免上传完整日志或桌面截图。

如果脉温帮到了你，欢迎点一颗 **Star**。如果你的 Mac 有一项读不到，欢迎[一起适配](CONTRIBUTING.md)，让同机型的下一位用户少走弯路。
