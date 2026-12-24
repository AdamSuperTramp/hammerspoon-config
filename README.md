# Hammerspoon Config

一套用于 macOS 的 Hammerspoon 配置。OCR识别可以独立使用。MacBook 和 Mac mini 的显示器自动化需要另行提供设备控制脚本，默认关闭。

## 先试 OCR识别

需要 macOS 15.2 或更高版本、Hammerspoon 和 Xcode 命令行工具。为 Hammerspoon 授予辅助功能和屏幕录制权限，释放其他应用占用的 ⌘⇧A。

在仓库根目录执行以下命令。激活脚本会备份现有的 `~/.hammerspoon/init.lua` 并切换入口，重载后原有配置将停止运行。已有自定义配置时，也可以只集成 [OCR 绑定](tools/ocr/bind.lua)。

```sh
tools/ocr/build.sh
scripts/activate.sh
```

从 Hammerspoon 菜单选择 Reload Config。按 ⌘⇧A 在单块屏幕内框选，识别结果复制到剪贴板，Esc 取消。识别在本机进行，详见 [构建与自测](tools/ocr/README.md)。

回滚时将脚本输出的备份目录中的 init.lua 用 `cp -P` 复制到临时文件，再用 `mv -f` 替换入口并重载。若原先没有入口，移除新建的软链接即可。原入口为软链接时保留其目标文件。

## 可选的显示器自动化

复制 `config/example.lua` 为 `config/local.lua`，按主机填写并取消对应注释。入口只加载一个主机配置。

| 配置 | 行为 |
| --- | --- |
| macbook | USB 在场时放行切源，音量键还要求显示器在线且音频 UID 匹配。可选自动音频、插线自动切 USB-C、合盖熄屏、开盖唤醒及 Dock 调整 |
| mac-mini | 设置 hdmiAudioUID 后按精确输出标识判断媒体键，未设置时按名称判断。Control 组合键全局生效，可选键鼠唤醒 |
| 未指定 | 仅在已构建时注册 OCR |

两端均使用 Control + F1/F2 调整硬件背光，Control + 1/2/3 切到 USB-C、HDMI 1、HDMI 2，Control + 4 打开电视桌面。Dock 模块面向内屏为主屏、Mi Monitor 为外屏且底部 Dock 常显的布局，锚定逻辑参考 [DockAnchor](https://github.com/bwya77/DockAnchor)。

**外部依赖**。此仓库不包含设备发现、配对、网络凭据及硬件控制器。只有已有兼容实现时才启用显示器配置。两端需要在 Hammerspoon 配置目录提供可执行的 redmi-discover.sh 和 redmi_monitor.py 及其依赖。发现脚本应在操作前核对目标身份，失败时返回非零值。Air 还依赖 Homebrew Python 3、controller 目录下的 usb_brightness.py、usb_source.py 和可执行的 usb_wake.py。具体参数与返回值见 [Air](profiles/macbook.lua)、[mini](profiles/mac-mini.lua) 和 [音量队列](integrations/volume.lua)。

Air 的切源、桌面、音量键和静音使用配对 USB 的 usb_source.py，失败不转局域网。Air 的 F11/F12 未静音时按功能中心「音量与静音 → 步长」调整（默认 2 级），静音时保持原按键行为。插入目标显示器 USB 时，若显示器已亮且不在 USB-C，会通过同一脚本切到 USB-C；只在现有 USB 事件中检查一次，不做轮询，可在功能中心关闭。合盖、拔线仍需网络。两台主机的 trioPrefix 均可选，供菜单栏应用接收音量与背光变更通知。

## 验证

启动 Hammerspoon 并安装其 hs 命令行工具后运行 `scripts/test.sh`。测试模拟键鼠、屏幕和设备操作，另行编译 Swift 排版测试。控制台查看 `hammerspoonConfigRoot` 确认加载位置，启用显示器后可用 `redmiDiagnostics()` 检查监听和最近任务。

### 鼠标与滚轮

在本仓库执行 `tools/finder-wheel/build.sh` 后重启 Hammerspoon（原生扩展随进程保留，日常设置无需重载）。在「功能设置 → 鼠标与滚轮」打开「按键与滚轮」。此处为独立实现，默认关闭。使用 Hammerspoon 自带的 LuaSkin 和辅助功能权限，无需常驻辅助程序。

- **切换**。原版仍启用时，Hammerspoon 自动让出按键与全局滚轮。到原版「通用」关闭启用开关即可试用，重新打开该开关即可切回。仅关闭原版窗口不会停掉 Helper。在「运行状态」刷新或用 `hs -c 'print(airMouse and airMouse.status())'` 查看，active 为本模块，original 为原版接管。若要完全停用本模块，在功能中心关闭「按键与滚轮」即可。访达可独立关闭。Air 与 mini 均已卸载原版 Mac Mouse Fix 及 Helper，直接由本模块接管。
- **按键**。中键原样通过，侧键 4 粘贴，侧键 5 单击调用 OCR识别，长按 ⌃A。三键均可在下拉菜单分配单击、双击和长按，选择「自定义…」可录入单键、组合键或单独的左右修饰键，也可手动选择。只设单击且主键为「无」时，修饰键按住生效、松开释放。若同时设置双击或长按，则识别手势后点按一次。长按阈值 250 毫秒，只有分配双击时才等待第二击（260 毫秒）。需要保留原生拖动时请将该键单击设为原样，并清空双击和长按。
- **滚轮**。参考 Mac Mouse Fix 3.0.8（`smooth = off`），`滚轮速度` 提供 **`原生 Mac` / `慢` / `中` / `快`** 四档（默认`快`），另配 **`精细模式（慢滑 1 行）`** 开关（默认开），均实时生效。`原生 Mac` 保留系统自身加速（仅应用反转与 Shift 横向）；`慢` / `中` / `快` 使用 `BezierCappedAccelerationCurve`（`160 ms` 起加速、`15 ms` 封顶，上限 `4 / 6 / 8` 行；关闭精细模式时起点为 `2 / 3 / 4` 行，开启时固定 `1` 行）与 3 格滚动平均。事件时间戳经 `mach_timebase_info` 换算，修复 `kCGHIDEventTap` 在 Apple Silicon 上的 Mach tick 单位差异。Shift 横向滚动，Control 模拟双指缩放。反转和加速只用于离散滚轮。触控板手势、惯性和硬件精细滚动由系统处理。mini 接收 UU 无修饰键、无阶段的合成滚动时，按双机实测把单轴 120 点的整数倍还原为发送端 1 至 8 行，不重复加速或反转。其他 UU 连续输入保留原始位移与时序，只补自然滚动方向标记。两机均开启自然滚动，面板按物理方向调节。UU 丢失了设备类型，恰好同值的触控板事件可能被识别为滚轮。版本或方向设置变更后复核。缩放使用非公开的 Quartz 手势字段，受系统和应用支持限制，Chromium 首格幅度较大。升级后用浏览器、预览图片和 PDF 复测。
- **访达**。按 ⌘1 切到图标视图，在“显示”菜单打开状态栏。指向图标区按 Control 滚轮，每条离散事件调整一次，可选修饰键、方向和步长。全局模块启用时复用同一滚轮监听，访达优先。其他情况下仅在访达前台监听，未构建扩展时可降级使用原版模拟手势。硬件刻度和事件数未必相同。
- **排查**。先核对原版 Helper 状态与辅助功能权限，重新构建后重启 Hammerspoon。实测时比较单格和连滚、面板步长、侧键响应、触控板及原版来回切换。不记录键鼠内容，不新增轮询。

### Hammerspoon 功能中心

在 macbook 或 mac-mini 配置下执行 `tools/center/build.sh`，重启 Hammerspoon 后左击锤子直达「Hammerspoon」，右击打开精简菜单，Hammerspoon 前台按 ⌘, 打开功能中心。右键保留「原生偏好设置…」和重新加载入口。从启动台、访达或 Dock 再次打开运行中的 Hammerspoon 时直接打开功能中心，不再弹出控制台；正常启动或登录自启不打开窗口。入口通过 `hs.openConsoleOnDockClick(false)` 和 `hs.dockIconClickCallback` 注册，不添加监听。要恢复控制台，可在控制台执行 `hs.openConsoleOnDockClick(true)` 并移除 `init.lua` 的 `air-reopen` 调用后重载。菜单扩展使用 /Applications/Hammerspoon.app 内的 LuaSkin 和 menuBarMenu，窗口使用系统 AppKit、WebKit。窗口程序位于忽略目录 .state。黄色按钮或 ⌘M 可最小化。点击 Dock 中的「Hammerspoon 功能中心」或用 ⌘Tab 切回可找回原窗口。关窗或 ⌘Q 时会等待最后一次写入完成，退出后图标消失。菜单扩展在进程内只加载一次，更新菜单源码后需重新构建并重启 Hammerspoon。升级 Hammerspoon 后如菜单不可用，重新构建并重启 Hammerspoon。也可在控制台运行 `showAirCenter()`。

- mini 提供鼠标、访达缩放和 OCR识别设置。显示器快捷键列入速查，局域网控制和键鼠唤醒状态列入运行状态，沿用 mini 主机配置。
- 「功能总览」可按开关筛选。速查按侧栏分类分组。点总览、快捷键或搜索结果定位到具体功能。六个分类共用连续滚动列表，悬停标题旁的 ⓘ 查看补充条件，点击固定，按 Esc 关闭。偏离默认值时可用开关左侧的 ↺ 恢复单项默认值。编辑单项时只更新对应设置卡片。运行状态优先列出异常，在打开或手动刷新时读取，未向设备发送测试命令。
- 「功能总览」的「全部」底部仅重置自定义功能。滚动动画跟随系统减弱动态效果设置。
- 「Hammerspoon」按需读取原生偏好，修改后立即写回并复核，崩溃报告重启后生效。面板要求 Dock 和菜单栏至少保留一个图标。控制台、关于、更新及内置偏好调用原生入口。
- 开关、选项和恢复默认自动保存，连续编辑合并写入，⌘S 可立即写入。成功时不弹窗，失败时在窗口底部提示。全部恢复后可在下一次修改或关闭前撤销。
- 配置按变更字段更新，日常设置无需重载。鼠标和访达共用滚轮入口，快捷键和监听器按需重新绑定。切换窗口跟踪或音频偏好不会模拟插拔或合盖。用 `node tests/center-save.cjs` 验证延迟回执、连续编辑与关窗写入。
- 设置仅在本机 hs.settings 的 airCenter.v1 中保存与默认值不同的字段。默认值来自 core/air-settings.lua 和主机原配置。
- 访达默认 Control 滚轮，可选 Option，后者需要鼠标驱动能传递相应滚轮事件。每格数值为单次接受事件的近似像素量。窗口恢复与空隙修复共用 dockGap。关闭合盖电源动作可独立保留窗口恢复。
- 若偏好导致异常，在 Hammerspoon 控制台执行 `hs.settings.clear("airCenter.v1"); hs.reload()`。功能中心入口不依赖窗口二进制的存在，构建失败不影响其他快捷键。
