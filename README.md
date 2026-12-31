# Tailnet CN

[![CI](https://github.com/Aludel/Tailnet-CN/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Aludel/Tailnet-CN/actions/workflows/ci.yml)

在 macOS 和 Windows 上用中文管理 Tailscale 设备。选中一台电脑，就能复制它的地址、查看连接状态，或把一批文件直接拖给它。

[中文下载页（自动校验）](https://aludel.github.io/Tailnet-CN/) · [从源码构建](#从源码构建) · [批量发送文件](#批量发送文件) · [查看中文提示](#查看中文提示) · [截图生成方式](docs/GALLERY.md) · [参与贡献](CONTRIBUTING.md) · [安全政策](SECURITY.md) · [MIT 许可](LICENSE)

> [!NOTE]
> **截图中的信息均为模拟数据。** 设备名、域名、IPv4 和 IPv6 由[生成器](tools/demo.py)随机生成。账户、文件名、大小和传输结果也是示例。图片由两端的原生界面绘制，没有读取真实设备清单或传输记录。

## 下载与安装

在[中文下载页](https://aludel.github.io/Tailnet-CN/)选择 macOS 或 Windows。浏览器会在本机自动核对 SHA-256，通过后才会请求保存，无需手动下载清单。若页面暂不可用，可从 [GitHub 原始 Release](https://github.com/Aludel/Tailnet-CN/releases/latest) 下载并[手动校验](docs/INSTALL.md#下载后核对文件)。

**Tailnet CN 是独立中文面板。** Mac 版界面对照 Tailscale 1.106.7，Windows 版界面参考 [Tailscale 1.106](https://tailscale.com/blog/windows-gui-features-1106)。这两个版本号只说明界面设计依据，面板未锁定官方客户端版本，也未确定最低兼容版本。无需为此降级。详见[版本与兼容范围](docs/INSTALL.md#版本与兼容范围)。

先安装 [Tailscale 官方客户端](https://tailscale.com/download) 并登录，再单独安装「Tailnet 中文」。面板不会替换官方应用或改写它的界面。两个界面控制同一条连接，在面板里断开连接或更换出口节点也会影响官方客户端。更新面板时请退出旧版中文面板，保持官方客户端运行。

| 平台 | 安装包文件名后缀 | 安装方法 |
| --- | --- | --- |
| Apple 芯片 Mac，macOS 26 及以上 | `macOS-arm64.dmg` | 打开磁盘映像，将「Tailnet 中文」拖入「应用程序」，推出映像后从「应用程序」打开。 |
| Windows 10 / 11 x64，.NET Framework 4.8 及以上 | `Windows-x64-Setup.exe` | 运行简体中文安装向导，按当前用户安装，从开始菜单打开「Tailnet 中文」。 |

下载文件名包含版本号。两端均内置中文词库，Windows 安装包不含可选的机翻运行库及模型。详见[离线翻译说明](docs/TRANSLATION.md)。

> [!IMPORTANT]
> macOS 应用使用临时签名，未经 Apple 公证。Windows 安装程序和应用未使用发布者证书签名。系统可能提示风险或阻止启动。请核对[文件校验值及签名说明](docs/INSTALL.md)，无法确认来源时请勿运行。

## 选择接收设备

用同一账户登录两台电脑的 Tailscale。确认两台设备都在线，且网络已启用 [Taildrop](https://tailscale.com/docs/features/taildrop)。

### 从 Mac 发给 Windows

在 **设备** 中选中 Windows 电脑。点右侧的 MagicDNS 主机名、IPv4 或 IPv6 可以直接复制。要发送文件，直接拖入地址下方的虚线框。

![macOS 中文设备页，选中模拟的 Windows 电脑，显示两种 IP 地址与文件拖放区](docs/images/macos-devices.png)

### 从 Windows 发回 Mac

在 **你的设备** 中选中 Mac。绿色圆点表示在线。可以复制所需地址，也可以直接点击 **选择文件…**。如果拖放没有反应，请用普通用户权限启动面板和资源管理器。

![Windows 中文设备页，选中同一组模拟设备中的 Mac，右侧显示文件传输区](docs/images/windows-devices.png)

## 批量发送文件

1. 从访达或资源管理器拖入多个文件，或点 **选择文件…**。逐个多选时，Mac 按住 <kbd>⌘</kbd>，Windows 按住 <kbd>Ctrl</kbd>。连续选择可用 <kbd>Shift</kbd>。文件夹请先压缩。
2. **核对设备和清单**。下图中三份文件合计 5 MB。若不同目录里有同名文件，清单会标出接收时使用的名称，源文件保持原名。
3. **点一次「发送」**，文件就会依次传输。确认前可按 <kbd>Esc</kbd> 取消。中途点 **停止发送** 会保留已送达的文件。

| macOS · 确认发送到 Windows | Windows · 确认发送到 Mac |
| :--- | :--- |
| ![Mac 确认清单，展示三份示例文件及总大小](docs/images/macos-confirm.png) | ![Windows 深色确认清单，展示相同的三份示例文件](docs/images/windows-confirm.png) |

### 只重试未成功的文件

下图中，PDF 和压缩包已经送达，只有照片发送失败。展开结果，点 **原因** 查看提示，再点 **重试**。确认框里只会出现这张照片。若传输曾被中断，建议先在接收端核对文件。

| macOS · 展开结果 | Windows · 查看失败原因 |
| :--- | :--- |
| ![Mac 显示两份已发送，一张图片待重试](docs/images/macos-retry.png) | ![Windows 显示失败原因入口和重试按钮](docs/images/windows-retry.png) |

## 从源码构建

官方客户端负责登录、组网和文件传输。构建脚本在仓库的 `build` 目录生成应用，保留原版客户端。两端均需 Python 3.9 或更新版本来生成项目图标。

用 Git 获取源码，再按所用系统执行下方命令。

```sh
git clone https://github.com/Aludel/Tailnet-CN.git
cd Tailnet-CN
```

### macOS

适用于 Apple 芯片、macOS 26 及以上版本。需安装带 macOS 26 SDK 的 Xcode，官方客户端应位于 `/Applications/Tailscale.app`。

```sh
bash macos/build.sh
```

打开 `build/macos/Tailnet 中文.app`。构建脚本使用本地临时签名。

### Windows

适用于 x64 Windows 10 或 11，需要 .NET Framework 4.8。将官方客户端安装在默认位置，然后在 Windows PowerShell 中运行。

```powershell
.\windows\Build.ps1
```

打开 `build\windows\TailnetCN.exe`。

再次构建前，请先移走输出目录中已有的 `.app` 或 `.exe`。

## 查看中文提示

| 操作 | macOS | Windows |
| --- | --- | --- |
| 刷新设备状态 | <kbd>⌘</kbd> + <kbd>R</kbd> | <kbd>F5</kbd> |
| 翻译提示 | <kbd>⌘</kbd> + <kbd>/</kbd> | <kbd>Ctrl</kbd> + <kbd>/</kbd> |
| 离线翻译 | Apple 英语和简体中文语言包 | 可选的 CTranslate2 引擎与英中模型 |

两端共用同一份[中文词库](shared/zh-Hans.json)，含 1,388 条记录，其中 243 条可匹配带参数的提示。可在 **故障排查** 中对照原文。Windows 源码版包含翻译适配器，运行库和模型需另行准备。详见[翻译组件与词库说明](docs/TRANSLATION.md)。

## 数据与隐私

**面板不会将你的设备清单、诊断文本或待发文件上传给项目维护者。** 翻译在设备上完成，发送文件需要你确认接收设备和清单。

- **设备和账户**　面板从本机 Tailscale 客户端读取设备、连接状态和当前账户的头像地址（`ProfilePicURL`）。
- **头像来源**　需要下载头像时，面板通过 HTTPS 只向该地址指定的主机请求图片。若缺少登录名或头像地址，或地址未通过检查，面板不会发起头像请求。允许的主机仅有以下十个。
  - Google 的 `lh1.googleusercontent.com` 至 `lh6.googleusercontent.com`（共六个）
  - GitHub 的 `avatars.githubusercontent.com`
  - Gravatar 的 `gravatar.com`、`www.gravatar.com` 和 `secure.gravatar.com`
- **头像缓存**　Mac 只在内存中保留头像。Windows 使用系统的数据保护机制为当前用户加密保存下载的图片。详见[头像请求与缓存](SECURITY.md#头像请求与缓存)。
- **文件清单**　面板只在当前会话中使用清单进行传输和重试。关闭结果不会删除已送达的文件。
- **公开反馈**　请勿上传真实的状态导出、账户、密钥、登录链接、诊断日志或个人桌面截图。需要示意图时可按[生成说明](docs/GALLERY.md)在 GitHub 托管环境中重新绘制。

查看[安全政策](SECURITY.md)了解联网、缓存和权限边界。如发现安全问题，请[私下向维护者报告](https://github.com/Aludel/Tailnet-CN/security/advisories/new)，避免在公开 Issue 或 PR 披露细节。

## 参与贡献

可通过[中文 Issue 表单](https://github.com/Aludel/Tailnet-CN/issues/new/choose)反馈故障、建议功能或纠正译文。提交改动前请阅读[贡献指南](CONTRIBUTING.md)。PR 标题写明类型和具体改动，例如 `fix: 重试时跳过已发送成功的文件`。

## 许可与第三方声明

本项目的原创代码和文档采用 [MIT 许可证](LICENSE)。在软件的所有副本或实质性部分中，请保留版权和许可声明。

下载页的 Apple、Microsoft 与 GitHub 图标来自 [Bootstrap Icons v1.13.2](https://github.com/twbs/icons/tree/afbfcbcb9bea79ea9923fa9ef82ea03d7ee6c01f)，遵循[原项目的 MIT 许可](site/icons-license.txt)。

Tailnet CN 是独立项目，与 Tailscale 官方客户端分开维护。Tailscale、WireGuard 等商标及词库中的第三方原文归各自权利人所有。官方客户端、第三方字体、运行库和翻译模型各自适用其原有许可。
