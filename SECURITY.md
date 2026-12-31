# 安全政策与用户信息保护

[**私下报告安全问题**](https://github.com/Aludel/Tailnet-CN/security/advisories/new) · 需要登录 GitHub。请勿在公开 Issue 或 PR 中披露漏洞细节。

**Tailnet CN 不会把你的设备清单、诊断文本或待发文件上传给项目维护者。** 面板不向本项目上报使用统计或诊断日志。翻译在设备上完成，发送文件需要你确认收件设备和文件清单。

这些保护有明确的范围。面板依赖操作系统、官方 Tailscale 客户端和你选用的离线组件。请在受信任的设备上使用，确认收件设备归属，并保管好系统账户。任何软件都无法保证在所有环境下绝无风险。

## 报告安全问题

若发现未确认就发送文件、接收设备错配、私人信息意外外发或凭据暴露，请暂停相关操作。检查评论、构建日志和附件中是否也含有相关信息。

1. 登录 GitHub，打开[私密漏洞报告表单](https://github.com/Aludel/Tailnet-CN/security/advisories/new)。也可以在[安全公告页](https://github.com/Aludel/Tailnet-CN/security/advisories)选择 **Report a vulnerability**。详见 [GitHub 私密报告指南](https://docs.github.com/en/code-security/security-advisories/guidance-on-reporting-and-writing-information-about-vulnerabilities/privately-reporting-a-security-vulnerability)。
2. 写明受影响的平台、系统版本、面板版本或提交号、触发条件、预期与实际行为、潜在影响。使用模拟数据给出最小复现步骤。不要附真实凭据、登录链接、用户文件或完整状态导出。
3. 在私密报告中与维护者跟进。若暂时无法打开表单，可在公开 Issue 中只请求私密联系方式，等取得私密渠道后再发送详情。

如凭据已经公开，请先通过签发服务[撤销或轮换凭据](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository)，再处理公开记录。删除帖子不能使泄露的凭据失效。

本政策覆盖本仓库的 macOS 和 Windows 面板、下载页、共享词库、构建和截图工具。请注明发现问题的版本。当前维护以 `main` 为准，旧版本也可以报告。请与维护者在私密渠道确认影响、讨论修复和披露时间。若问题只涉及官方客户端或服务，请使用 [Tailscale 的安全报告渠道](https://tailscale.com/security-policies/incident-response)。

## 下载页如何处理数据

[中文下载页](https://aludel.github.io/Tailnet-CN/)由 GitHub Pages 托管。浏览器从同一站点获取页面、模拟截图、版本清单和所选的安装包。GitHub 会接收正常的网页请求。网页没有第三方统计或外部字体，不读取设备清单，不回传校验结果。SHA-256 校验在浏览器中完成，只能确认文件与发布包一致。请同时留意[发布者签名和系统提示](docs/INSTALL.md#下载后核对文件)。

## 面板如何处理数据

| 操作 | 数据处理与边界 |
| --- | --- |
| 登录、显示设备和连接状态 | 登录由官方客户端处理。面板调用本机客户端，读取显示所需的账户、设备、网络地址、偏好和健康提示。面板不要求输入账户密码或 Tailscale 密钥。[macOS 实现](macos/Bridge.swift) · [Windows 实现](windows/Core.cs) |
| 翻译和故障排查 | 先查本地词库。未匹配时可使用系统或自行安装的[离线组件](docs/TRANSLATION.md)，面板不会将文本交给在线翻译服务。准备语言包可能需要联网。界面会遮盖部分常见凭据，仍可能显示主机名、地址和路径。 |
| 加载账户头像 | 面板只请求当前账户的头像，地址由本机 Tailscale 客户端提供。接收请求的 Google、GitHub 或 Gravatar 服务器可看到请求路径、查询参数和出口 IP。详见[头像请求与缓存](#头像请求与缓存)。 |
| 复制地址、置顶和打开链接 | 复制会将所选内容写入系统剪贴板，可能被剪贴板历史或同步功能保留。Mac 会在本机偏好中记录置顶设备标识和 Dock 显示选项。打开管理控制台时，浏览器请求可能包含所选设备的地址。 |
| 发送和重试 | 面板先显示接收设备和文件清单。确认后，逐项复核目标、文件大小和修改时间，再交给官方客户端通过 [Taildrop](https://tailscale.com/docs/features/taildrop) 发送。重名处理只影响接收名称，保留本机源文件。重试会再次确认并跳过已成功的文件。停止发送无法撤回已送达的副本。[Mac 发送流程](macos/Taildrop.swift) · [Windows 发送流程](windows/Batch.cs) |
| 改动网络 | 断开连接或更改 DNS、路由及出口节点等选项时，面板会先请求确认，再调用官方客户端。确认后可能改变流量路径或中断远程会话。[macOS 实现](macos/Model.swift) · [Windows 实现](windows/Panel.cs) |

## 头像请求与缓存

[macOS](macos/Bridge.swift) 和 [Windows](windows/Core.cs) 面板读取本机 `tailscale status --json` 的结果，用 `Self.UserID` 找到当前账户，再读取 `User[Self.UserID].ProfilePicURL`。启动和刷新状态时，面板会自动检查是否需要下载头像，无需打开账户页。面板只请求这个地址，不会依次查询三家服务，也不会下载其他成员的头像。

登录名或头像地址缺失时，面板不发起头像请求。地址必须使用 HTTPS，端口为默认的 443，且不能带用户名、密码或片段。主机名须与下表中的一项完全匹配，忽略大小写，不接受其他子域名。

| 头像服务 | 允许的主机名 |
| --- | --- |
| Google | `lh1.googleusercontent.com`、`lh2.googleusercontent.com`、`lh3.googleusercontent.com`、`lh4.googleusercontent.com`、`lh5.googleusercontent.com`、`lh6.googleusercontent.com` |
| GitHub | `avatars.githubusercontent.com` |
| Gravatar | `gravatar.com`、`www.gravatar.com`、`secure.gravatar.com` |

头像请求不携带 Cookie，也不跟随重定向。请勿公开完整头像地址，路径或查询参数中可包含账户标识。

- **[macOS](macos/Profile.swift)**　面板仅在内存中保留头像。面板运行期间，若登录名和头像地址不变，下载成功后至少间隔 1 小时才会在刷新状态时重新请求，失败后至少等 5 分钟再试。
- **[Windows](windows/Portrait.cs)**　面板用 Windows 数据保护 API（DPAPI）为当前用户加密下载的图片，保存到 `%LOCALAPPDATA%\TailnetCN\Portrait.bin`。缓存与登录名和头像地址绑定。若匹配的图片可读且写入不足 24 小时，面板直接使用缓存。满 24 小时后，面板在下次检查时先显示旧图，再尝试更新。这个期限只用于判断是否刷新，面板不会按时限自动删除图片。

刷新失败时，面板继续显示当前账户已有的头像。没有可用图片时，面板显示姓名或登录名的首字，或使用默认账户图标。

## 公开反馈前

- 请用[模拟设备与模拟文件](docs/GALLERY.md)重现问题。公开前请移除真实的账户、头像、设备名、网络地址、本地路径、文件名和登录链接。
- 检查截图文字、附件元数据、提交记录与日志。遮盖凭据的规则只能识别部分格式，完整诊断输出可能包含私人数据。
- 维护者不会要求你在公开仓库提供密码、验证码、私钥或访问令牌。
