# 翻译

[English](translator.md)

在任何应用里选中文字，按 **Ctrl+\`**，译文就出现在旁边的弹窗里。中文译成英语，英语译成中文，弹窗会写明这次是怎么译的。macOS 和 Windows 都能用。可以接本机的 [Liftgate](https://github.com/acking-you/liftgate) 网关，也可以接支持 OpenAI Responses API 的自己的服务。

## 怎么用

- **选中了文字**：马上开始翻译，边译边显示。**复制**（⌘C 或 Ctrl+C）复制译文，或你在译文里选中的部分。原文可以编辑时，**替换原文**（⌘回车或 Ctrl+Enter）用译文盖掉它。
- **没有选中文字**：打开输入框。按回车翻译，Shift+回车换行。剪贴板内容列在输入框下面，点一下，或者在输入框为空时按回车，才会发送。也可以在「翻译」页改成直接翻译剪贴板。
- **这次译成别的语言**：点左上角的语言方向。选择只管这一段文字。点**仅这次**可以变成**一直用**，再点一次变回来。
- 按 Esc、点别处或再按一次快捷键，弹窗关闭。点图钉可以让它留着。
- 超过 8,000 个字会先问你，同意后才发送。也可以只翻译前 2,000 字。

### 译成哪种语言

语言在本机识别，不联网。

| 原文是 | 译成 |
| --- | --- |
| 中文 | 英语 |
| 英语 | 中文 |
| 中英混排 | 看哪种为主：汉字数占汉字数与英文单词数之和的三成以上就算中文 |
| 其他语言，比如日语、法语 | 中文，或在「翻译」页选的语言 |

设为「一直用」的语言会代替这条规则。原文本来就是这种语言时，仍按自动规则翻译。

## 快捷键

在「翻译」页可以录制别的快捷键。除了功能键，都要带上 Ctrl、Alt 或 Command。按键按位置记住，换键盘布局不受影响。在 Windows 上，如果是在某个应用里切换布局，要等下次切换窗口后才生效。

- **VS Code** 和同类编辑器用 Ctrl+\` 开关终端。弹窗会问一次要不要让给它们。
- **远程桌面和虚拟机**保留这个快捷键，因为在那里按下的键属于屏幕上的那台电脑。想在里面也用翻译，就在「翻译」页把它们从列表里去掉；也可以加上别的应用。
- 快捷键已经被别的程序占用时，Windows 会拒绝，页面上会写明。macOS 无从得知，两个程序可能都会响应。有的输入法也用 Ctrl+\`，比如 Rime。
- 在开启了 Windows 快捷键的 Mac 上不建议用 Alt+D：在浏览器里 Isthmus 会把它变成“跳到地址栏”。

## 翻译服务

### Liftgate

Isthmus 会在安装目录和 `PATH` 里找 `lg`，在 `~/.liftgate`（或 `LIFTGATE_HOME`）里找网关的状态，然后使用 `lg` 自己会用的那个网关，包括远端网关，什么都不用填。模型默认是 Liftgate 的标题模型，可以另选。网关没启动时会先运行 `lg up`，可以关掉。

Liftgate 会把缓存命中低的请求内容存在它自己的目录里，翻译请求大多都算。可以在它的面板里关掉。

### 自己的服务

填地址、API key 和模型。请求发到 `<地址>/responses`，流式返回，并带上 `store: false`。只有 Chat Completions 的服务用不了，**测试连接**会告诉你。家里或公司内网的服务直接连接，其他的走「设置 › 关于」里的[代理](updates.md#update-proxy)。

## 权限

在 Mac 上，读取和替换选中的文字需要辅助功能权限。Isthmus 接管键盘时已经有了。没有权限时弹窗会直接打开输入框。有的应用不提供选中的文字，要经过剪贴板读取，这时在 macOS 15.4 及以后还需要在「从其他 App 粘贴」中把 Isthmus 设为「始终允许」。Windows 不需要授权，但以管理员身份运行的程序不允许 Isthmus 读取或粘贴。

## 隐私

- 只发送你要翻译的文字，只发给你选的服务。服务要求跳转到别的服务器时会拒绝。
- API key 保存在钥匙串或 Windows 凭据管理器里，不写进文件和日志。地址换成别的服务器时会清掉它。
- 密码管理器复制的内容不会列出，也不会发送。焦点在密码框里时什么都不读。
- 有的应用不提供选中的文字，Isthmus 会让它复制一次，随后立即还原剪贴板，这次复制不会同步到已配对的设备。文件共享在运行时，应用晚了两秒以内才复制的也会还原，除非弹窗先关了。剪贴板里有无法还原的内容时，Isthmus 不会动它。
- **替换原文**也通过剪贴板粘贴，粘贴后还原。无法还原时，比如 Mac 不允许 Isthmus 自行读取剪贴板，译文会留在剪贴板里。
- Isthmus 不保存翻译记录。弹窗关闭，文字就没了。

## 实现

| 部分 | 位置 |
| --- | --- |
| 语言、设置、key、查找 Liftgate、请求内容 | [`isthmus-translate`](../crates/isthmus-translate/src/lib.rs)，由它把[各自独立的 crate](architecture.md#crates) 合在一起 |
| 借用剪贴板来复制或粘贴 | [`isthmus-clipboard/src/borrow.rs`](../crates/isthmus-clipboard/src/borrow.rs) |
| 快捷键、选中的文字、弹窗的窗口 | [`Translator.swift`](../ui/macos/Runner/Translator.swift)、[`translator*.cpp`](../ui/windows/runner/translator.cpp) |
| 收发请求、弹窗、「翻译」页 | [`ui/lib/src/translate`](../ui/lib/src/translate/popup_controller.dart)、[`pages/translate`](../ui/lib/src/pages/translate/translate_page.dart) |

弹窗是同一个进程里的第二个 Flutter 引擎，第一次翻译时启动，之后一直留着，所以后面打开很快。Runner 用 `--translator-popup` 启动它。它不注册插件，也不接收变更提示，因为这两样都属于主窗口的引擎。语言和代理随每段文字一起传给它。

Rust 准备请求，自己不联网。发送由 Dart 完成，和更新一样。收到服务的结束事件，译文才算完整，只有完整的译文才能替换原文。

### 通道

主引擎上的 `isthmus/translator`：

| 调用 | 内容 |
| --- | --- |
| `configure` | `code`、修饰键、`keptBy` 和 `context`；返回 `on`、`taken` 或 `off` |
| `pause` | 是否正在录制新的快捷键；返回值同上 |
| `open` | 无；不带选中文字打开弹窗，显示后返回 |
| `openSettings` | 由 Runner 发出：显示「翻译」页 |

弹窗引擎上的 `isthmus/translator_popup`：

| 调用 | 内容 |
| --- | --- |
| `open` | 由 Runner 发出：`text`（可无）、`knownEmpty`、`secure`、`editable`、`trusted`、`appId`、`appName`、`context` |
| `closed` | 由 Runner 发出：窗口已关闭 |
| `ready` | Dart 一侧开始监听 |
| `show` | `selection`、`pointer` 或 `screen`；返回那里能容纳的高度 |
| `resize` | 内容的高度；第一次调用后窗口才显示 |
| `close`、`pin`、`drag`、`openSettings` | 无 |
| `giveBack` | 隐藏弹窗；返回原来的应用是否重新拿到键盘 |

### `translate.json`

在数据目录里，和 `settings.json` 放在一起。改写时每一层都保留不认识的键。读不了的文件会报错，不会被改动。

| 键 | 内容 |
| --- | --- |
| `enabled` | 是否使用快捷键，未设置时为开启 |
| `shortcut` | `key`（W3C 代码，如 `Backquote`）、`control`、`option`、`shift`、`command` |
| `provider` | `liftgate` 或 `custom` |
| `liftgate` | `model`（空表示标题模型）、`autoStart` |
| `custom` | `url`、`model` |
| `target` | 一直用的语言，null 表示自动 |
| `otherTarget` | 其他语言译成什么，未设置时为 `zh` |
| `withoutSelection` | `ask` 或 `clipboard` |
| `remoteDesktops` | 远程桌面是否保留快捷键 |
| `exceptions` | 其他保留快捷键的应用：`id`、`name` |
| `vscodeAsked` | 是否已经回答过 VS Code 的问题 |

## 限制

- 只支持 Responses API，只翻译文字，没有历史记录和术语表。
- 可以译成中文、英语、日语、韩语、法语和德语，能识别的语言更多。
- 在终端里，只有终端提供选中的文字，或响应复制快捷键时，才读得到。
