# 中文提示和离线翻译

在 Mac 按 **⌘ /** 或在 Windows 按 **Ctrl + /** 打开翻译入口。输入 `permission denied` 可以查到“权限不足”。输入 `3 days` 可以看到“3 天”。看到“离线机翻”时，请结合原文检查主机名、地址和错误代码。

两端先查同一份 [中文词库](../shared/zh-Hans.json)。当前有 1,388 条记录，其中 1,145 条为固定文案，243 条带匹配模板。macOS 构建将它复制到应用资源目录，Windows 构建将它嵌入可执行文件。只修改仓库里的 JSON 不会改变已安装的应用。

这项功能处理面板收到的提示以及手动输入的文本。它不会翻译其他应用的通知或系统登录窗口。不要把口令、密钥和登录链接粘贴到翻译框。

## macOS

[AppleLocal](../macos/Offline.swift) 使用系统的英语到简体中文翻译。首次准备语言包时，系统可能要求确认下载。语言包可用后，面板在设备上翻译未收录的提示。如果语言包不可用，仍可以查询词库并查看原文。

## Windows

基础版可以直接显示中文界面、查询词库、查看原文和发送文件。可选的离线机翻需要与 [Translate.py](../windows/Translate.py) 兼容的 Python 运行库和模型。仓库不下载或分发这些组件。

构建脚本只把适配器复制到输出目录。若自行配备翻译引擎，请在 `TailnetCN.exe` 旁保留下列结构。

```text
Offline/
├── Translate.py
├── Runtime/
│   ├── python.exe
│   ├── python314._pth
│   └── … 运行库和依赖
└── Engine/
    ├── sentencepiece.model
    └── model/
        ├── model.bin
        └── … 配套配置和词表
```

- [LocalTranslator](../windows/Local.cs) 使用私有的 x64 Python 3.14 运行库。它以隔离模式启动，`python314._pth` 需要包含标准库和依赖所在的相对路径。仅把依赖装到系统 Python 中无法满足此条件。
- 运行库要能导入 [CTranslate2](https://opennmt.net/CTranslate2/) 和 [SentencePiece](https://github.com/google/sentencepiece)。[翻译适配器](../windows/Translate.py) 需要配套的英中模型和分词器，使用 CPU 推理。
- 引擎未安装、模型不兼容或翻译超时，面板会保留原文和词库可用的释义。适配器不会调用在线翻译服务。下载组件前请核对来源、版本与许可。

## 维护公共词库

[macOS](../macos/Language.swift) 和 [Windows](../windows/Core.cs) 都先按英文原文 `e` 查找中文释义 `z`，匹配时忽略大小写。固定文案的 `p`、`t` 和 `f` 留空。

```json
{"e":"permission denied","z":"权限不足","p":"","t":[],"f":""}
```

带变量的提示按词库顺序尝试匹配。`p` 是正则表达式，`t` 是填入变量前后的中文片段。`f` 中每一位对应一个捕获组，`0` 保留原值，`1` 尝试继续查询词库。下例保留天数。

```json
{"e":"%d days","z":"%d 天","p":"\\A([0-9]{1,18}) days\\z","t":[""," 天"],"f":"0"}
```

例如 `ping: permission denied` 中，`ping: %v` 的 `f` 为 `1`，因此括号里可以继续显示“权限不足”。新增模板时，若有 `n` 个捕获组，`t` 应有 `n + 1` 段，`f` 应有 `n` 位。请限制变量长度，并检查模板能否在两端匹配。

通过[托管截图工作流](GALLERY.md)验证时，两端在绘图前会用各自的面板加载器读取词库，核对模板数量、捕获组和占位符，并检查上述三条示例。日志中的 `Glossary verified` 会列出记录数和模板数。其他词条的翻译质量仍需人工核对。

词库包含用于识别 Tailscale 提示的英文原文、示例值和第三方署名。请保留相关声明。贡献时用模拟值重写示例，勿粘贴真实诊断日志、个人地址、设备名或凭据。
