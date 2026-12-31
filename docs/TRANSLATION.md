# 中文提示和离线翻译

两端都先查 [shared/zh-Hans.json](../shared/zh-Hans.json)。可在 Mac 按 **⌘ /** 或在 Windows 按 **Ctrl + /** 打开翻译入口。输入 `permission denied` 即可看到“权限不足”。看到“离线机翻”时，请结合原文检查主机名、地址和错误代码。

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

每条记录的 `e` 和 `z` 分别表示英文文本和中文释义。准确匹配优先。没有变量的词条使用空的 `p`、`t`、`f`。

```json
{"e":"Permission denied","z":"权限不足","p":"","t":[],"f":""}
```

含变量时，`p` 是两端都支持的匹配式，`t` 在捕获内容之间插入中文，`f` 按捕获顺序指定是否递归翻译。下例中的 `0` 保留设备名。

```json
{"e":"%s is offline","z":"%s 已离线","p":"^(.+) is offline\\.?$","t":[""," 已离线"],"f":"0"}
```

请用自行编写的通用示例验证词条。不要直接粘贴真实诊断日志、个人地址和设备名称。
