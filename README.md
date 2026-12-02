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

### 首版使用方法

在菜单栏打开 **Extra Dimming…**，选择屏幕，以 1 个百分点为步长调整 0–95% 的调暗量。要获得比系统最低非黑屏档位更暗的画面，先用系统亮度键调到该档，再提高调暗量。将滑块调回 0% 可复原当前屏幕，菜单栏的 **Reset Extra Dimming** 可一次复原所有屏幕。退出应用后遮罩随窗口移除。

使用 Xcode 打开 `BetterDummy.xcodeproj` 并构建 `BetterDummy`。项目使用独立的应用标识，首次构建可使用本机签名配置。社区版当前没有更新源。

滑块显示的是黑色遮罩不透明度。背光档位由 macOS 独立控制，菜单栏等系统界面可能位于遮罩上方。首版只对独立桌面启用逐屏调暗，数值在当前运行期间保留。
