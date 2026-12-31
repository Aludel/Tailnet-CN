# 用模拟设备生成文档截图

README 的画面来自项目的原生视图。macOS 使用 AppKit 和 SwiftUI，Windows 使用 WPF。截图程序只绘制窗口里的控件，不捕获桌面、系统菜单栏、通知、文件选择器或其他窗口。为了在一张图中展示设备信息，截图使用比默认窗口更高的画布。

## 在 GitHub 上重新生成

1. 打开仓库的 [Native screenshots](https://github.com/Aludel/Tailnet-CN/actions/workflows/gallery.yml)，点 **Run workflow**。
2. 默认同时渲染两端。也可以只选一个平台。种子留空时使用本次运行编号。要复现同一组设备和地址，请填写相同的整数。输入框只需要数字，不要粘贴设备信息。
3. 从运行页面下载 `gallery-macos` 和 `gallery-windows`。默认每个压缩包只包含三张 PNG。勾选 1× 对照选项时，Mac 压缩包里还会有三张以 `1x-` 开头的原尺寸图，用于检查字体和布局。
4. 查看两端的设备页、确认清单和重试结果。确认没有缺字、遮挡、真实信息或意外窗口，再将选定图片放入 [images](images/)。

Mac 默认使用 Apple 芯片运行器。勾选 Intel 选项会改用托管的 Intel Mac 绘制截图，不改变应用的 arm64 构建目标。

工作流只接受手动触发，使用 GitHub 托管运行器，仓库权限为只读。它不提交图片，也不会将应用、模型、模拟 JSON 和字体上传为构建产物。不要将截图任务改到登录了个人账户的电脑上运行。

## 模拟数据的边界

- [生成器](../tools/demo.py)只根据整数种子构造一套五台设备的网络。两台电脑在各自画面中互为接收端。域名使用 `.example.invalid`，显示名固定为“模拟用户”。
- IPv4 来自 [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737) 的三个文档地址段，IPv6 来自 [RFC 3849](https://www.rfc-editor.org/rfc/rfc3849) 的 `2001:db8::/32`。这些地址不能用来连接示例设备。
- [Mac 渲染入口](../tools/gallery/Gallery.swift) 和 [Windows 渲染入口](../tools/gallery/Gallery.cs)只向控件提供文件名、字节数和模拟结果。它们不读取磁盘上的同名文件，也不发起传输。截图构建使用 `GALLERY` 编译标记，禁止启动 Tailscale 命令。
- [导出器](../tools/gallery/export.py)检查设备与地址的一致性、图片尺寸、数据完整性并按白名单保留 PNG 必要数据。它只接受 `devices`、`confirm` 和 `retry` 三类视图。删除元数据无法抹去画面中的文字，因此仍需人工看图。

## 关于字体和图标

托管 Windows 运行器通过[字体准备脚本](../tools/gallery/fonts.py)获取固定版本的 [Noto Sans CJK SC](https://github.com/notofonts/noto-cjk/tree/165c01b46ea533872e002e0785ff17e44f6d97d8/Sans)。它只供 WPF 在该任务中绘制中文，不安装进系统，也不随应用发布。普通构建使用系统字体。项目图标由[绘图脚本](../tools/artwork.py)生成。

本页示例使用种子 `52958960272`。截图时应用不在前台，macOS 的连接开关可能呈灰色，实际状态以“已连接”文字和设备在线标记为准。系统版本、缩放、字体和设备数量也会影响显示效果。模拟的失败结果只用于解释操作。
