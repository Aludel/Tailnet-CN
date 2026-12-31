# 安装、校验和卸载

打开[中文下载页](https://aludel.github.io/Tailnet-CN/)，在对应系统旁点「下载 DMG」或「下载 EXE」。浏览器在本机核对安装包的大小和 SHA-256，只有匹配时才会请求保存同一份文件。无需运行命令或单独下载校验清单。网页不会启动安装程序。

若校验通过后没有看到下载，请先检查浏览器的下载列表，也可点「再次保存」。下载中断或校验失败时不会保存，请刷新后重试。如仍有异常，请勿运行文件。校验只能确认文件与发布包一致，不能代替发布者签名。

## 下载后核对文件

若网页尚不可用、浏览器不支持自动校验，或你希望独立核对，可从 [GitHub 原始 Release](https://github.com/Aludel/Tailnet-CN/releases/latest) 获取安装包和同一版本的 `SHA256SUMS.txt`。这些直接下载的文件不会经过网页自动校验。GitHub 自动生成的 Source code 压缩包用于查看源码。

在下载目录运行对应命令。下面以 1.4.0 为例，其他版本请替换文件名中的版本号。

**macOS 终端**

```sh
shasum -a 256 Tailnet-CN-1.4.0-macOS-arm64.dmg
```

**Windows PowerShell**

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath .\Tailnet-CN-1.4.0-Windows-x64-Setup.exe
```

将结果与校验清单里**同名文件**的 64 位十六进制值逐位比较，字母大小写可以忽略。如果值不同，停止安装并检查下载来源。校验值用来确认文件内容一致，无法代替发布者身份验证。

- Mac 应用使用临时签名，没有 Developer ID 签名和 Apple 公证。请查看 [macOS 打开应用时的安全提示](https://support.apple.com/zh-cn/102445)。
- Windows 安装程序和面板没有 Authenticode 发布者签名。系统可能显示“未知发布者”或拦截运行。可参考 [Microsoft 对应用签名的说明](https://learn.microsoft.com/en-us/windows/apps/develop/smart-app-control/code-signing-for-smart-app-control)。

遇到安全策略拦截时请保留系统保护。若对文件来源有疑问，请勿继续安装。也可以先审阅代码并[从源码构建](../README.md#从源码构建)。

## 版本与兼容范围

示例文件名中的 **1.4.0** 是中文面板 Tailnet CN 的版本号。面板通过本机的 [Tailscale 命令行接口](https://tailscale.com/docs/reference/tailscale-cli)读取设备状态、修改网络设置和发起文件传输。登录、组网与实际传输由官方客户端完成。

| 平台 | 中文面板的界面对照版本 | 在中文面板查看本机官方客户端版本 |
| --- | --- | --- |
| macOS | Tailscale 1.106.7 | 打开「关于 Tailnet 中文」，查看「Tailscale 客户端」 |
| Windows | [Tailscale 1.106 的设备页和出口节点页](https://tailscale.com/blog/windows-gui-features-1106) | 打开「设置」中的「关于」，查看「Windows 版 Tailscale」 |

在 Tailnet CN v1.4.0 的「关于」页点「复制版本信息」，只会复制已读取到的面板和 Tailscale 客户端版本号。若未读到客户端版本，复制结果为 `Tailnet CN v1.4.0`。

**对照版本只说明界面设计依据。** 面板没有锁定某个官方版本，也没有经过逐版本的兼容性测试。截图和 CI 使用的 `1.106.0-demo` 是[模拟数据](../tools/demo.py)，不能据此推断最低支持版本。

建议使用官方稳定版，无需为对齐版本号而降级。两套界面共用本机 Tailscale 连接。为避免互相覆盖，请在一个界面里修改 DNS、出口节点等设置，等状态刷新后再切换到另一个界面。

如果升级官方客户端后设备列表、设置或文件传输出现异常，请先在官方客户端确认状态，再通过[故障反馈](https://github.com/Aludel/Tailnet-CN/issues/new?template=01-bug.yml)提供系统版本、面板版本、官方客户端版本和使用模拟数据的复现步骤。请勿粘贴完整状态输出。

## 安装与更新

两个系统均需自行安装 [Tailscale 官方客户端](https://tailscale.com/download) 并登录。更新之前，请等待当前文件传输结束，退出旧版「Tailnet 中文」。不要把中文面板覆盖到官方客户端上。

- **Mac** 需 Apple 芯片和 macOS 26 或更高版本。打开 DMG，将「Tailnet 中文」拖到「应用程序」，推出映像后再打开面板。官方客户端应在 `/Applications/Tailscale.app`。
- **Windows** 需 x64 版 Windows 10 或 11 及 .NET Framework 4.8 或更高版本。运行中文安装向导。默认安装到当前用户的 `%LOCALAPPDATA%\Programs\TailnetCN`，可从开始菜单打开。面板调用官方客户端的 `%ProgramFiles%\Tailscale\tailscale.exe`，请保留默认安装目录。

安装只包含中文面板与配套资源。内置词库可直接使用。Mac 可准备系统语言包，Windows 需要另配可选的[离线翻译组件](TRANSLATION.md)。首次启动请确认设备列表与官方客户端一致，选择目标并核对名称后再发送文件。

## 卸载

先退出中文面板。Mac 将「应用程序」中的「Tailnet 中文」移到废纸篓。Windows 从「设置」的应用列表找到「Tailnet 中文」，选择「卸载」。这些操作会保留独立安装的 Tailscale 客户端和已经接收的文件。系统偏好、用户缓存和另行添加的离线组件可能保留，详见[数据处理说明](../SECURITY.md)。

## 安装包来源

维护者在 [Build installers](https://github.com/Aludel/Tailnet-CN/actions/workflows/installers.yml) 选择发布提交所在的分支，手动触发 GitHub 托管构建。该工作流只有仓库读取权限，无法自行发布版本。核对运行对应的提交、测试结果和摘要后，再将两个安装包与同一批构建的 SHA-256 清单发布到同一个版本。

- [Mac 打包脚本](../packaging/macos/package.sh) 使用系统磁盘工具。托管任务挂载、复制、推出映像，再检查应用签名、架构、文件清单、词库和启动退出。
- [Windows 打包脚本](../packaging/windows/Package.ps1) 使用 [Inno Setup](https://jrsoftware.org/isinfo.php) 及其仓库中的[简体中文语言文件](https://github.com/jrsoftware/issrc/blob/cfdf48923178df4b4f040e038b423aa555a61ffc/Files/Languages/Unofficial/ChineseSimplified.isl)。脚本核对语言文件的 SHA-256。托管任务在空白账户中安装，检查快捷方式、程序资源和词库，再启动并卸载面板。

这些检查不登录个人账户，也不进行真实网络组网或文件传输。两端词库和模拟画面通过[单独的托管任务](GALLERY.md)验证。

## 下载页如何更新

[PR 预览](../.github/workflows/download-preview.yml)只从已发布的稳定版构建，在 GitHub 托管环境验证下载和错误处理，并提供模拟界面的页面截图。它不会部署网页，也不会把 PR 预检安装包提供给访客。

发布正式版后，[发布事件](../.github/workflows/release-published.yml)通知受保护的 `main` 运行[下载页部署](../.github/workflows/pages.yml)。构建会重新读取最新正式版，确认标签、提交和资产来自同一版本，核对文件名、大小、GitHub 资产摘要与原始校验清单。只有全部匹配才会部署。若失败，原页面保持不变。维护者可在 `main` 手动重跑 [Deploy download page](https://github.com/Aludel/Tailnet-CN/actions/workflows/pages.yml)，然后核对页面版本并分别试下载两个安装包。

部署完成后，维护者可在 `main` 手动运行 [Download page preview](https://github.com/Aludel/Tailnet-CN/actions/workflows/download-preview.yml)。请选择与已部署页面一致的源码版本。手动运行时，托管的 Chromium 和 WebKit 会额外访问线上中文下载页，核对刷新前后的页面与版本资源，逐字节比对实际下载的 DMG、EXE 和正式版文件。可在 `download-page-live` 产物中查看线上桌面和手机明暗截图。检查不会执行安装包或重新部署页面。
