# MacBook Air 和 Mac mini OCR识别


在同一块屏幕内按 ⌘⇧A 后拖动框选，收到左键松开事件时和 50 毫秒后各检查一次 macOS 的 HID 与会话左键状态。任一状态仍按下就继续框选，等待下一次松开事件。两次都确认松开才截图识别并复制文字。期间若在同一屏幕重新按下左键或继续拖动，保留原起点继续框选。Esc、右键或 60 秒超时会退出。未识别到文字时保留原剪贴板。十字光标旁两行数字依次为当前屏幕内的横、纵坐标，拖动时改为宽、高，单位为 macOS 逻辑点。

复制的是纯文本。程序按行高、左右边缘与行距判断正文折行，清理汉字之间的多余空格。列表、链接、明显的代码行尽量保留换行，间距大的横向列以制表符分隔。复杂分栏、代码缩进和合并单元格无法保证还原。

Hammerspoon 注册快捷键，复制成功后在鼠标所在屏幕正中间显示「✅ OCR复制」1.5 秒。提示不包含识别内容。复制成功时播放一次 macOS 自带的 Glass 音效（音量系数 0.3），取消或失败时静音，不依赖 Snapzy。Swift 程序按需启动，AppKit 提供框选界面，ScreenCaptureKit 只截取选区静态图，Vision 在本机识别简中、英语和繁中。程序不采集音频，不保存截图或识别日志，不发起网络请求。通用剪贴板仍遵循系统和第三方剪贴板工具的设置。

## 构建与启用

1. 使用 macOS 15.2 或更新版本和 Xcode 命令行工具，在仓库根目录运行 `tools/ocr/build.sh`。二进制写入已忽略的 `.state/screen-ocr`。
2. 在 Snapzy 中停用 OCR 全局快捷键，保留原键位。确认 Hammerspoon 有辅助功能和屏幕录制权限。
3. 重载 Hammerspoon。执行 `hs -c 'print(screenOCRHotkey and screenOCRHotkey.enabled)'` 应返回 true。若缺少二进制，配置不会占用快捷键。
4. 自测可在 Hammerspoon 控制台执行下方代码。参数 0 为主屏，1 为第二块屏幕。测试短暂显示中英文测试卡，模拟反向框选、中途松开再按下、按住期间误报松开并检查独立剪贴板。退出码 0 表示通过，4 表示取图失败，7 表示测试结果不匹配或找不到指定屏幕。

```lua
ocrTestTask = hs.task.new(os.getenv("HOME") .. "/Projects/hammerspoon-config/.state/screen-ocr",
    function(code) print(code) end, {"--self-test", "0"})
ocrTestTask:start()
```

在参数数组末尾增加 `"--multiline"` 可测试松开后直接恢复拖动及英文折行。纯排版回归测试在仓库根目录执行：

```sh
mkdir -p .state
swiftc tools/ocr/Layout.swift tests/ocr/main.swift -o .state/ocr-layout-test
.state/ocr-layout-test
```

## 切回 Snapzy

退出框选后将 `.state/screen-ocr` 改名为 `.state/screen-ocr.off`，重载 Hammerspoon，再到 Snapzy 的快捷键设置中重新启用 OCR 的 ⌘⇧A。重新构建会恢复二进制，切回前先释放 Snapzy 的同一热键。
