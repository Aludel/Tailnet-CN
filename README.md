# Tailnet CN

面向 macOS 和 Windows 的 Tailscale 中文桌面面板。可以在设备列表里查看连接状态、复制地址，或把多个文件一次发送到自己的另一台设备。

> 本项目是独立客户端面板。网络连接与文件传输由已安装的 [Tailscale 官方客户端](https://tailscale.com/download) 完成。文档中的设备、账户、域名、IPv4、IPv6、文件和传输结果均为模拟数据。

## 一次发送多个文件

1. 在两台设备上登录同一账户，确认已允许使用 [Taildrop](https://tailscale.com/docs/features/taildrop)。
2. 打开 **设备**，选择一台在线的接收设备，找到 **文件传输（Taildrop）**。
3. 从访达或资源管理器拖入多个文件。也可以点 **选择文件…**，在 Mac 上按住 ⌘，在 Windows 上按住 Ctrl 多选。连续选择可用 Shift。
4. 核对设备、文件清单和总大小，点一次 **发送**。点 **重试** 只会列出尚未确认成功的文件。

文件夹请先压缩。不同目录中的同名文件会在清单上标出接收名称。停止发送会保留已经送达的文件，中断后请先核对接收端。

## 从源码构建

两端均需 Python 3.9 或更新版本来生成项目图标。请在仓库根目录运行相应的构建命令。

### macOS

适用于 Apple 芯片、macOS 26 及以上版本，需要带 macOS 26 SDK 的 Xcode。

```sh
bash macos/build.sh
```

构建产物位于 `build/macos/Tailnet 中文.app`，使用本地临时签名。请将官方客户端安装在 `/Applications/Tailscale.app`。

### Windows

适用于 x64 Windows 10 或 11，需要 .NET Framework 4.8。在普通用户权限的 Windows PowerShell 中运行。

```powershell
.\windows\Build.ps1
```

构建产物位于 `build\windows\TailnetCN.exe`。程序按默认安装路径查找 Tailscale。使用普通用户权限启动面板，方便从资源管理器拖入文件。

## 提示翻译与隐私

- 两端共用[中文词库](shared/zh-Hans.json)。Mac 可使用 Apple 翻译的英中离线语言包。Windows 的[翻译适配器](windows/Translate.py)需要额外的运行库和模型，基础构建保留词库和原文。
- 面板从本机 Tailscale 客户端读取当前网络状态。头像可能通过 HTTPS 从账户头像服务加载。请勿把真实账户信息、设备清单、登录链接或诊断日志发到公开仓库。
- 文档所用界面由[模拟数据生成器](tools/demo.py)和[原生视图渲染程序](tools/gallery)生成。两端使用相同的随机种子，所有地址均来自文档专用地址段。
