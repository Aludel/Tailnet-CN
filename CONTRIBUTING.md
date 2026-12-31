# 为 Tailnet CN 贡献代码和翻译

界面、词条、文档和复现步骤都欢迎提交。**如果问题可能暴露账户、凭据或文件，请阅读[安全政策](SECURITY.md)并[私下报告](https://github.com/Aludel/Tailnet-CN/security/advisories/new)，不要在公开 Issue 或 PR 里描述细节。**

## 从哪里开始

| 想做的改动 | 先看这里 | 提交时说明 |
| --- | --- | --- |
| 修正中文或补充提示 | [词库格式和匹配规则](docs/TRANSLATION.md) | 模拟的英文输入、期望译文，以及变量应该保留还是翻译 |
| 修改 macOS 或 Windows 界面 | [macos](macos/) 和 [windows](windows/) | 操作路径、修改前后的行为、受影响的平台 |
| 修改文件传输 | [Mac 发送流程](macos/Taildrop.swift) 和 [Windows 批次处理](windows/Batch.cs) | 目标选择、确认、取消和失败重试的行为 |
| 更新文档图片 | [模拟截图指南](docs/GALLERY.md) | 使用的平台、模拟场景和截图结果 |

报告一般问题前，先[搜索已有 Issue](https://github.com/Aludel/Tailnet-CN/issues)。新建时请选择[故障反馈、功能建议或词条翻译纠错](https://github.com/Aludel/Tailnet-CN/issues/new/choose)。故障反馈请写明系统版本、面板版本或提交号、重现步骤、期望和实际结果。涉及新增权限、联网或数据保存方式时，建议先讨论必要性和替代方案。

## 从分支到 PR

1. Fork 仓库，在最新的 `main` 上新建分支。例如 `git switch -c fix/transfer-retry`。
2. 每个 PR 聚焦一个问题。更改词库时不要顺带改动无关词条或重排模板，匹配顺序会影响结果。
3. 按文件选择要提交的改动。用 `git diff --cached --stat` 和 `git diff --cached` 复核内容，检查图片、示例数据和提交身份。希望隐藏私人邮箱时，使用 [GitHub 提供的 noreply 地址](https://docs.github.com/account-and-profile/how-tos/email-preferences/setting-your-commit-email-address)。
4. 将分支推送到自己的 Fork，向本仓库的 `main` 提交 PR。按[所选模板](#选择-pr-模板)说明改动原因、验证结果和仍需核查的部分。

## 选择 PR 模板

在 GitHub 网页新建 PR 时，正文会自动填入[通用模板](.github/pull_request_template.md?plain=1)。没有关联 Issue 也可以提交。要沿用某张 Issue 表单的字段，可在写正文前选用下面的专用模板。

| 对应的 Issue 表单 | PR 模板 | PR 标题示例 |
| --- | --- | --- |
| [故障反馈](https://github.com/Aludel/Tailnet-CN/issues/new?template=01-bug.yml) | [01-bug.md](.github/PULL_REQUEST_TEMPLATE/01-bug.md?plain=1) | `fix: 修复多文件确认窗口漏列文件的问题` |
| [功能建议](https://github.com/Aludel/Tailnet-CN/issues/new?template=02-feature.yml) | [02-feature.md](.github/PULL_REQUEST_TEMPLATE/02-feature.md?plain=1) | `feat: 支持按名称筛选设备` |
| [词条翻译纠错](https://github.com/Aludel/Tailnet-CN/issues/new?template=03-translation.yml) | [03-translation.md](.github/PULL_REQUEST_TEMPLATE/03-translation.md?plain=1) | `fix(i18n): 将设备离线提示中的「已注销」改为「已离线」` |

打开表中的 PR 模板，复制 Markdown 源文替换默认正文即可。已在 Issue 中写清的步骤可直接引用。预览会隐藏注释里的示例，但提交后原文仍然公开，请勿在注释中填写私人信息。

也可以通过[比较页面的地址](https://docs.github.com/zh/pull-requests/reference/using-query-parameters-to-create-a-pull-request)自动填入专用模板。先选好分支，再在地址末尾加 `?quick_pull=1&template=01-bug.md`，将文件名换成表中对应项。地址中已有 `?quick_pull=1` 或 `?expand=1` 时，只需追加 `&template=01-bug.md`。

PR 标题请沿用下面的类型格式，不要照搬 Issue 的 `[故障]`、`[建议]` 或 `[翻译]` 前缀。

## PR 标题和提交信息

采用 [Conventional Commits](https://www.conventionalcommits.org/zh-hans/v1.0.0/) 风格。使用小写类型、英文冒号和一个空格，后面写清改了什么。范围可省略，也可以写成 `fix(windows): 修复长文件名遮住发送按钮的问题`。

| 类型 | 示例 |
| --- | --- |
| `fix` 修复问题 | `fix: 重试时跳过已发送成功的文件` |
| `feat` 增加功能 | `feat: 支持一次拖入多个文件` |
| `docs` 更新文档 | `docs: 补充离线语言包的安装说明` |
| `refactor` 重构 | `refactor: 统一设备名称的显示逻辑` |
| `test` 验证行为 | `test: 覆盖同名文件的接收名称` |
| `ci` 工作流 | `ci: 为截图任务增加深色外观检查` |
| `build` 构建与打包 | `build: 更新 Windows 安装向导` |
| `chore` 日常维护 | `chore: 更新忽略文件列表` |

词条纠错用 `fix(i18n)`，增加提示覆盖可用 `feat(i18n)`。有不兼容变更时在冒号前加 `!`，并在正文写明影响和迁移步骤。避免只写“修复问题”或“更新代码”。

## 持续集成与合并

每个 PR 都要通过[三项检查](https://github.com/Aludel/Tailnet-CN/actions/workflows/ci.yml)。提交新改动或编辑 PR 标题会触发重新检查。

| 检查名称 | 验证内容 |
| --- | --- |
| `PR title` | 校验上表中的标题格式。未通过时直接编辑 PR 标题即可。 |
| `macOS native` | 构建 Apple 芯片版面板，检查词库、模板和模拟设备界面。 |
| `Windows native` | 构建 x64 面板，检查词库、模板和模拟设备界面。 |

`main` 接受通过 PR 提交的改动。分支须与最新的 `main` 同步，三项检查全部通过后，只有仓库所有者可以合并。没有额外的审批人数要求。合并后 CI 会在 `main` 再运行一次。

### GitHub 未分配到 Mac 时

[自动重试](.github/workflows/retry-macos.yml)只处理 `main` 最新推送和以它为目标、仍开放且未改动 CI 定义的同仓 PR。首次 CI 整体失败，另两项已通过，只有 `macOS native` 被取消，且没有分配机器、没有执行步骤、GitHub 明确报告托管机器分配失败时，才会**单独重跑这项检查一次**。

只有容量提示、主动取消、构建或测试失败、超时、过期提交、来自 Fork 的 PR 和已有重跑都不会触发。即使提交没变，编辑 PR 标题后也只看最新一次 CI。

独立工作流只运行受保护 `main` 上的脚本，用临时令牌读取 GitHub 元数据并请求重跑，不读取 PR 产物或缓存。若记录不完整或重试后仍未分配到机器，请先确认最新运行没有排队中的重试，再由有权限的维护者在 Actions 中单独重跑 `macOS native`。

## 如何说明验证结果

- 修改**词库**时，提供至少一组模拟输入和预期输出。模板还应提供一条不该匹配的输入，说明如何处理占位符。两端共用同一份 JSON，请注明分别验证了哪些平台。
- 修改**界面**时，说明窗口尺寸、缩放或明暗外观中哪些与改动有关。截图只使用[生成器](tools/demo.py)提供的模拟数据。注意长文本、键盘焦点和切换页面时的位置。
- 调整**文件传输**时，说明取消是否阻止发送、重试是否跳过成功项。模拟结果与真实传输分开写。真实传输只用获授权的测试设备和无敏感内容的测试文件。
- 只改**文档**时，核对链接、命令与示例即可，无需发起真实连接。

CI 不上传图片。需要下载模拟截图时，请手动运行 [Native screenshots](https://github.com/Aludel/Tailnet-CN/actions/workflows/gallery.yml)。对工作流有写入权限时，可在 GitHub 托管环境选择待验证分支和平台，按[截图指南](docs/GALLERY.md)构建并检查模拟画面。没有权限时请在 PR 中写明需要哪项协助。构建和模拟截图无法证明真实传输或离线模型可用。未执行的检查请明确标注“未验证”。

## 保护个人数据

只提交必要的源码、文档和模拟素材。不要上传状态导出、原始日志、真实设备名、网络地址、用户目录、头像、密钥、登录链接、模型或构建产物。检查截图中的文字和元数据，公开前也要检查提交历史。`.gitignore` 无法清除已经跟踪的内容。

提交前请确认有权贡献相关内容。项目原创部分使用 [MIT 许可证](LICENSE)。引入第三方素材或依赖时，请注明来源和许可，保留上游署名。
