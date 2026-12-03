<img src=".github/Icon-1024.png" width="230" alt="App icon" align="left"/>

<div>
<h2>BetterDummy OpenSource Edition</h2>
<p>Dummy Display for Apple Silicon Macs to Have Custom HiDPI Resolutions - an app from one of the makers of <a href="https://github.com/MonitorControl/MonitorControl">MonitorControl</a>.<p>
<a href="https://github.com/waydabber/BetterDummy/releases"><img src=".github/macos_badge_noborder.png" width="175" alt="Download for macOS"/></a>
</div>

<br />
  
<hr>
  
## About

This branch is to hold the source code for BetterDummy OpenSource Edition.

## 社区版长期目标

以 BetterDummy 的 MIT 开源分支为起点，对照 BetterDisplay 公开功能逐步补齐日常显示管理能力。每个里程碑按功能选择实现方案，优先采用可用的 macOS API，并比较开源方案在系统版本、内外屏、连接方式、权限和故障恢复上的表现。采用第三方代码时，记录来源、版本及许可，并保留署名。参考 [BetterDisplay 的开源说明](https://github.com/waydabber/BetterDisplay/discussions/233)、[BetterDisplay 发布记录](https://github.com/waydabber/BetterDisplay/releases)。

| 顺序 | 里程碑 | 参考与验收 |
| --- | --- | --- |
| 1 | 低亮度与精细调节 | 首版提供逐屏软件调暗和一键复原。后续对照 [MonitorControl](https://github.com/MonitorControl/MonitorControl) 和 [Crisp](https://github.com/didriksg/Crisp) 比较遮罩、Gamma 和硬件控制，验证最低非黑屏档位以下的连续调节、全屏、睡眠唤醒和多屏插拔。 |
| 2 | 统一亮度与外屏控制 | 按设备探测原生亮度、DDC/CI 和软件调暗能力，让同一滑块在硬件最低非黑屏档位衔接软件调暗。逐项验证亮度、音量、对比度、输入切换和快捷键，在不支持的设备上准确显示可用能力。参考 [MonitorControl](https://github.com/MonitorControl/MonitorControl) 和 [Crisp](https://github.com/didriksg/Crisp)。 |
| 3 | HiDPI、虚拟屏和显示器编排 | 优先发现系统已提供的缩放模式，评估虚拟屏和覆盖配置作为候选。逐步加入自定义分辨率、刷新率、排列、旋转、镜像和配置预设。分辨率与布局变更应具备超时恢复。参考 [Crisp 发布记录](https://github.com/didriksg/Crisp/releases)。 |
| 4 | 自动化和高级图像控制 | 在统一的显示状态模型上提供 CLI、快捷指令和场景切换。随后评估色彩配置、色温和 XDR/EDR 增亮，按设备支持情况测试恢复、持续可用性和 HDR/SDR 切换。参考 [Crisp](https://github.com/didriksg/Crisp) 和 [BetterDisplay 发布记录](https://github.com/waydabber/BetterDisplay/releases)。 |
| 5 | 画中画、串流和高级设备管理 | 优先用 [ScreenCaptureKit](https://developer.apple.com/documentation/ScreenCaptureKit) 验证显示器和窗口采集、权限变更及断开恢复。EDID 覆盖、HDMI-CEC 等按接口与设备实测逐项纳入，并验证原配置恢复。 |

### 使用方法

在菜单栏打开 **Extra Dimming…** 并选择屏幕。滑块向左调暗、向右调亮，步长为 1 个百分点。DDC 外屏的实际背光档位取决于显示器硬件。原生亮度可控的屏幕在 6.25% 的低背光档衔接额外调暗区，Apple Silicon 上能通过 DDC/CI 唯一识别的外屏也支持背光和软件调暗衔接，其余屏幕可在 0–95% 范围内使用软件调暗。菜单栏的 **Reset Extra Dimming** 可复原所有软件遮罩，退出应用也会移除遮罩。

勾选 **Use brightness keys (5% per press)** 并在 macOS 辅助功能中授权后，每次按实体亮度键调整 5 个百分点，范围端点会截断。控制窗口获得焦点时，亮度键调整选中的屏幕。其他时候优先调整内建屏，没有内建屏时调整主屏。

选择支持 DDC/CI 的外屏后，面板会显示该设备报告支持的 **Contrast**（对比度）和 **Monitor volume**（显示器音量）。对于支持读取当前输入并提供输入源列表的设备，可选择 **Input**，然后点击 **Switch Input** 切换。显示器音量对应显示器的扬声器或音频输出。

通过菜单栏的 **Display Modes** 为独立实体屏切换分辨率和刷新率。菜单将 HiDPI 和标准模式分组，标记当前模式，并显示 macOS 提供的刷新率。选中模式后有 15 秒可点击 **Keep** 保存，点击 **Revert** 或等待超时可恢复原模式。

通过 **Display Presets → Save Current Configuration…** 保存所有当前实体屏的分辨率、刷新率、排列和主屏。以后在 **Apply Preset** 下选择预设，再在 15 秒内确认。应用前会检查已连接屏幕和可用模式，配置不匹配时会保留当前设置。

在 **Create new dummy → Custom Virtual Display…** 输入名称、像素尺寸和刷新率。选中 **HiDPI (2×)** 时，像素尺寸为渲染尺寸，界面分辨率为其一半。例如 2560×1440 对应 1280×720 的 HiDPI 模式。自定义虚拟屏会随应用设置保存，可从菜单重新连接或移除。

连接虚拟屏后，可从该屏的 **Mirroring** 菜单选择实体屏和镜像方向。可将实体屏映射到虚拟屏，也可由虚拟屏提供要镜像到实体屏的内容。开始或停止镜像都需要在 15 秒内确认。确认后的镜像设置适用于当前登录会话。应用退出时会解除由它开启且仍生效的镜像。

使用 Xcode 打开 `BetterDummy.xcodeproj` 并构建 `BetterDummy`。项目使用独立的应用标识，首次构建可使用本机签名配置。社区版当前没有更新源。

在仓库中运行以下命令可验证 DDC/CI 报文、输入源列表和通道匹配。

```sh
xcrun swiftc BetterDummy/Support/DDCBrightness.swift Tests/DDCBrightnessChecks.swift -o /tmp/betterdummy-ddc-checks
/tmp/betterdummy-ddc-checks
```

额外调暗百分比表示黑色遮罩的不透明度，复原遮罩时保留背光档位。菜单栏等系统界面可能位于遮罩上方。当前支持独立桌面，额外调暗量在当前运行期间保留。原生背光使用 macOS 的 DisplayServices 接口。DDC/CI 要求显示器和接口支持该协议，并在显示器菜单中启用。应用按 EDID 匹配设备，通道不明确或通讯失败时使用软件调暗。切到没有信号的输入后，可用显示器的实体按键切回。外屏硬件读写仍待连接设备实测。协议和匹配参考 [m1ddc](https://github.com/waydabber/m1ddc/tree/9d75fb6)。
