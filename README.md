<p align="center"><img src="AppIcon.svg" width="112" alt="SpotJSON"></p>
<h1 align="center">SpotJSON</h1>
<p align="center">原生 macOS JSON 编辑器 · Swift / AppKit · 本地处理</p>

**[下载 macOS 安装包（DMG）](https://github.com/MMMGAPE/SpotJSON/releases/latest)** · 通用版（Apple 芯片和 Intel） · macOS 14.0+

在 Releases 页面的 **Assets** 中选择 `.dmg` 文件，打开后将 SpotJSON 拖入「应用程序」。更新前请保存内容并退出旧版。安装包使用本地临时签名，未经 Apple 公证，首次打开可能被系统拦截。也可按下方步骤自行构建。

如果旧版图标带有禁止符号，请推出旧磁盘映像，确认「关于本机」中的系统版本至少为 macOS 14，重新下载 **1.4.6 或更新的通用版**。macOS 26 及以上使用液态玻璃，较早系统使用系统毛玻璃。若遇到安全提示，请核实来源并参阅 [Apple 的说明](https://support.apple.com/zh-cn/102445)，无需关闭系统安全保护。

SpotJSON 用于查看、编辑和转换 JSON。复制一段 JSON，按 `⌘ Space` 搜索 `SpotJSON` 并启动，应用会尝试读取并格式化剪贴板中的内容。再次唤起已运行的应用会返回原窗口，不会覆盖当前编辑。也可以直接粘贴或按 `⌘ O` 打开文件。

## 功能

- 语法高亮、行号、逐级折叠和长文本换行缩进。复制折叠节点时保留完整内容。
- 格式化、压缩、转义、去除注释，保留 JSON 字段顺序和数字原始写法。
- 查找、单次替换和全部替换，支持正则表达式、全字匹配及区分大小写。
- 过滤示例：`.data[0]`、`.items.map(x=>x.id)`。仅支持部分路径语法，不执行任意 JavaScript。
- 从 URL 参数、XML 或基础 YAML 转入 JSON；将 JSON 转为 XML 或 TypeScript 类型。

## 本地构建

使用 macOS 26 或更新版本，安装包含 macOS 26 或更新 SDK 的 Xcode Command Line Tools，确保 `swiftc`、`lipo` 和 `codesign` 可用。此为构建环境要求，安装 DMG 不需要开发工具。基础 YAML 转换还需要 `/usr/bin/ruby` 及其 YAML、JSON 标准库。

```sh
git clone https://github.com/MMMGAPE/SpotJSON.git
cd SpotJSON
./build.sh
open build/SpotJSON.app
```

构建脚本使用本机临时签名，不会自动安装。可将 `build/SpotJSON.app` 拖到「应用程序」。Spotlight 是启动入口，不会自动根据剪贴板内容推荐操作。

## 快捷键

| 快捷键 | 操作 |
| --- | --- |
| ⌘ N / ⌘ O | 新窗口 / 打开文件 |
| ⌥ F | 格式化 |
| ⌥ C | 压缩并复制 |
| ⌥ \\ | 压缩转义并复制 |
| ⌘ ↩ | 复制格式化结果 |
| ⌘ F / ⌘ R | 查找 / 替换 |
| ⌘ G / ⇧ ⌘ G | 下一处 / 上一处 |

## 运行核心测试

```sh
mkdir -p build
swiftc Core.swift Tests/main.swift -o build/core-tests
./build/core-tests
```

## 数据与限制

应用在本地处理文本，不需要账号或网络服务。启动时会检查剪贴板；如包含敏感内容，请留意屏幕显示。当前解析上限为 5,000,000 字节，嵌套深度上限为 128 层。YAML 和 XML 导入是格式转换，不保证保留原始注释或排版；请通过「更多操作 → 保存结果」另存 JSON。

## 开源协议

本项目采用 [MIT 许可证](LICENSE)。
