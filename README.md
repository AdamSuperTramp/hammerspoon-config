# Hammerspoon Config

一套用于 macOS 的 Hammerspoon 配置。框选取字可以独立使用。MacBook 和 Mac mini 的显示器自动化需要另行提供设备控制脚本，默认关闭。

## 先试框选取字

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
| macbook | USB 在场时放行切源，音量键还要求显示器在线且音频 UID 匹配。可选自动音频、合盖熄屏、开盖唤醒及 Dock 调整 |
| mac-mini | 设置 hdmiAudioUID 后按精确输出标识判断媒体键，未设置时按名称判断。Control 组合键全局生效，可选键鼠唤醒 |
| 未指定 | 仅在已构建时注册 OCR |

两端均使用 Control + F1/F2 调整硬件背光，Control + 1/2/3 切到 USB-C、HDMI 1、HDMI 2，Control + 4 打开电视桌面。Dock 模块面向内屏为主屏、Mi Monitor 为外屏且底部 Dock 常显的布局，锚定逻辑参考 [DockAnchor](https://github.com/bwya77/DockAnchor)。

**外部依赖**。此仓库不包含设备发现、配对、网络凭据及硬件控制器。只有已有兼容实现时才启用显示器配置。两端需要在 Hammerspoon 配置目录提供可执行的 redmi-discover.sh 和 redmi_monitor.py 及其依赖。发现脚本应在操作前核对目标身份，失败时返回非零值。Air 还依赖 Homebrew Python 3、controller 目录下的 usb_brightness.py 和可执行的 usb_wake.py。具体参数与返回值见 [Air](profiles/macbook.lua)、[mini](profiles/mac-mini.lua) 和 [音量队列](integrations/volume.lua)。

Air 的 subnet 填写可信 /24 网段前三段。volume-target 必须先验证 USB、设备地址和型号，再仅输出一个 IPv4 地址。音量模块复核网段和当前输出后直接向设备发送一次 HTTP 请求。两台主机的 trioPrefix 均可选，供菜单栏应用接收音量与背光变更通知。

## 验证

启动 Hammerspoon 并安装其 hs 命令行工具后运行 `scripts/test.sh`。测试模拟键鼠、屏幕和设备操作，另行编译 Swift 排版测试。控制台查看 `hammerspoonConfigRoot` 确认加载位置，启用显示器后可用 `redmiDiagnostics()` 检查监听和最近任务。
