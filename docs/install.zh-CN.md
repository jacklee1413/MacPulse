# 安装脉温 2.8.0

[返回首页](../README.zh-CN.md) · [English](install.md) · [下载 30 秒安装视频 (MP4)](https://github.com/jacklee1413/MacPulse/releases/download/v2.8.0/HeatTrail-2.8.0-install-zh.mp4) · [GitHub Release](https://github.com/jacklee1413/MacPulse/releases/tag/v2.8.0)

**Apple 芯片 · macOS 14+ · 未经 Apple 公证。** 仅有临时签名，首次打开可能受阻。请先确认来源可信。

在苹果菜单的「关于本机」确认芯片和 macOS 版本。不支持 Intel。仅在一台 M5 Pro MacBook Pro 上核对过硬件读数。

<a href="https://github.com/jacklee1413/MacPulse/releases/download/v2.8.0/HeatTrail-2.8.0-arm64.zip"><img src="../assets/install/download-zh.png" width="326" alt="安装脉温 2.8.0 · ZIP"></a>

下图为操作示意，菜单栏读数为模拟值。系统版本不同，界面和提示文字可能有所变化。

## 1. 下载应用压缩包

在项目首页点击「下载脉温 2.8.0」，或在发布页 Assets 里选择 HeatTrail-2.8.0-arm64.zip。GitHub 的 Source code 仅含源码，需要自行编译。请核对发布者 jacklee1413 和仓库 MacPulse。

![下载应用压缩包](../assets/install/zh-1.png)

可选校验 · [SHA256SUMS.txt](https://github.com/jacklee1413/MacPulse/releases/download/v2.8.0/SHA256SUMS.txt) · ZIP SHA-256

`8a5162ab956f34133bb0824da899beb745418251bfaf50cecc70941ef0caa574`

校验值可以核对文件是否一致，无法证明开发者身份。

## 2. 解压到本机

在访达的「下载」里连按 ZIP，进入 HeatTrail 文件夹。浏览器已解压时可以直接进入。找到「脉温.app」，访达可能隐藏 .app 后缀。若只看到 build.py 和源代码，请回到第 1 步。

![解压到本机](../assets/install/zh-2.png)

## 3. 移到「应用程序」，再打开

将「脉温.app」拖到访达侧栏的「应用程序」。若已有同名应用，先停止操作，核对旧版和数据位置后再决定是否替换。连按「应用程序」里的脉温。无需打开终端。

![移到「应用程序」，再打开](../assets/install/zh-3.png)

## 4. 看清首次打开的提示

正常启动可跳到第 6 步。本版只有本地临时签名，没有 Developer ID 签名，未经 Apple 公证。若仅提示无法验证开发者，请先关闭提示并核对来源。若提示已损坏、包含恶意软件或会损害电脑，或无法确认来源，请停止安装。

![看清首次打开的提示](../assets/install/zh-4.png)

## 5. 只在确定可信时确认这个应用

若仅遇到无法验证开发者的提醒，确认来源与文件可信后，在尝试打开后一小时内进入「系统设置 → 隐私与安全性」。核对被阻止的是「脉温」，再点「仍要打开」，按系统提示确认。若没有此选项或设备受单位管理，请停止并咨询管理员。保留系统安全保护。

![只在确定可信时确认这个应用](../assets/install/zh-5.png)

苹果官方帮助 · [在 Mac 上安全地打开 App](https://support.apple.com/zh-cn/102445)

## 6. 看菜单栏，点击温度

脉温在屏幕顶部菜单栏运行。等待第一轮采样，点击温度展开，点面板外或按 Esc 收起。在面板底部切换中文或英文。缺失读数显示为「—」。日常监测不需要启动验机测试。

![看菜单栏，点击温度](../assets/install/zh-6.png)

## 更新、卸载与反馈

- 先结束正在进行的验机并退出脉温，再移动或替换应用。开源版标识为 `org.macpulse.monitor`，同名的其他构建可能有独立记录。
- 卸载前取消「登录自启」并退出，然后仅将应用移到废纸篓。历史记录单独保存在 `~/Library/Application Support/org.macpulse.monitor/`。
- 读数缺失请看[机型兼容说明](compatibility.md)，或[反馈机型和缺失字段](https://github.com/jacklee1413/MacPulse/issues/new?template=compatibility.md)。请勿上传序列号和原始日志。
