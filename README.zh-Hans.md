<p align="center">
  <img src="Resources/AppIcons/dark.png" width="120" alt="">
</p>

<h1 align="center">巧麦（ClickMic）</h1>

<p align="center">把小米蓝牙遥控器变成 Mac 的无线麦克风和快捷键盘。</p>

<p align="center">
  <a href="https://github.com/luciochen233/ClickMic/releases/latest"><b>下载 Mac 版</b></a> · <a href="README.md">English</a>
</p>

<p align="center">
  <img src="docs/screenshots/zh-Hans/buttons.png" width="860" alt="巧麦的“按键”页，左边是 3D 遥控器，右边的表格列出每个按键的动作">
</p>

按住遥控器的语音键说话，巧麦就会把你说的话输入到当前的输入框。

<p align="center">
  <img src="docs/screenshots/zh-Hans/preview.png" width="700" alt="说话时，小遥控器分三步变成文本框">
</p>

巧麦免费、开源，不用注册账号。你的声音、文字和设置都留在这台 Mac 上。只有下载你添加的语言时才会联网。

## 功能

- **语音输入。** 在任何 App 里都能说话。文字显示在屏幕底部，可以边说边显示，也可以在每次停顿后显示。松开语音键后，文字会进入输入框。没有选中输入框时，文字会留在剪贴板里，按 ⌘V 就能粘贴。添加几种语言后，巧麦会听出你说的是哪一种。[怎样开始](#开始语音输入)
- **你的词语。** 可以添加人名和专有词，也可以填写巧麦要改正的错误。
- **其他语音输入工具。** Typeless、Vokie 等工具可以继续使用，巧麦通过[虚拟麦克风](#虚拟麦克风)把遥控器的声音送给它。
- **Mac 的麦克风。** 不用遥控器也能说话，这台 Mac 的任何麦克风都可以。
- **自动调整音量。** 无论离麦克风远近，你的声音都一样大。可以关闭。
- **自定义按键。** 除语音键外，每个按键的单击、双击和长按都能设置动作：键盘按键、快捷键、打开 App、滚动、移动鼠标指针。点击 3D 遥控器上的按键，或从全部按键的表格里选择。
- **键盘。** 添加用数据线或蓝牙连接的键盘，可以把任何一个键改成另一个键。Windows 键盘可以这样得到地球仪（Fn）键，例如改在 Delete 键上。巧麦打开时，改过的键才会生效。界面上可以显示全尺寸键盘或 Candysign 键盘的图片。
- **App。** 用遥控器直接跳到某个 App 的输入框，或滚动它的页面。
- **历史记录。** 可以保存你说的所有话的文字和录音，密码框除外。使用其他语音输入工具时，只针对你添加的 App。
- **9 种语言，说话和界面都能用。** 简体中文、繁体中文、英语、日语、韩语、德语、法语、西班牙语和巴西葡萄牙语。借助 AI 就能[把界面翻译成新的语言](Translations/README.md)（英文说明），不用写代码。

## 截图

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/zh-Hans/button.png" alt="3D 遥控器上选中了确定键，旁边是动作列表"><br>点击遥控器上的按键，设置单击、双击和长按时做什么。</td>
    <td width="50%"><img src="docs/screenshots/zh-Hans/connection.png" alt="深色模式下的“连接”页和 3D 遥控器"><br>查看遥控器和麦克风的状态（图为深色模式）。</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/zh-Hans/voice.png" alt="“语音输入”页和试用输入框"><br>添加你说的语言，然后试一试。</td>
    <td width="50%"><img src="docs/screenshots/zh-Hans/statistics.png" alt="“使用统计”页和使用日历"><br>查看按键次数和说话时长。</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/zh-Hans/words.png" alt="“语音输入”页，可以选择文字什么时候显示，下面是人名和专有词的列表"><br>选择文字什么时候显示，添加人名和专有词。</td>
    <td width="50%"><img src="docs/screenshots/zh-Hans/setup.png" alt="设置向导中选择遥控器的一页，右边是 3D 遥控器"><br>设置向导帮你连接遥控器，并逐项试用。</td>
  </tr>
</table>

截图中的数据为示例。

## 准备

使用巧麦需要：

- 搭载 Apple 芯片、macOS 14 或更高版本的 Mac；或 macOS 13 或更高版本的 Intel Mac
- 能联网，用来下载语言
- 可选：小米蓝牙遥控器 2（RC001）或 2 Pro（RC003）。没有遥控器时，巧麦使用 Mac 的麦克风，以后可以再添加遥控器。

如果想用其他语音输入工具，还需要那个工具和一个[虚拟麦克风](#虚拟麦克风)。

## 安装

1. 从[最新版本](https://github.com/luciochen233/ClickMic/releases/latest)下载巧麦。Apple 芯片（M1 或更新）的 Mac 选 **apple-silicon**，Intel Mac 选 **intel**。在苹果菜单 >“关于本机”里可以看到是哪一种。
2. 打开下载的文件，把 ClickMic 拖到“应用程序”。
3. 打开巧麦。它没有 Apple 的证书签名，所以第一次会被 macOS 拦下。请前往“系统设置”>“隐私与安全性”（macOS 27.3 中叫“隐私与安全”），滚动到下方，点击“仍要打开”。

随后由设置向导引导你设置权限和语言；如果有遥控器，还会完成配对和语音测试。

更新时，先退出巧麦，再下载新版本并替换旧的。设置会保留。新版本也会被 macOS 拦下一次，权限需要重新允许；如果列表里已经有巧麦，请先把它移除。

### 自己构建

需要一台搭载 Apple 芯片的 Mac、Xcode 27 或更高版本，以及 [Rust](https://rustup.rs) 1.88 或更高版本。测试时使用的是 Xcode 27.3，它需要 macOS 26.6 或更高版本。先打开一次 Xcode，让它完成自己的初始设置。然后打开“终端”，依次运行下面两条命令，下载源码、构建并安装：

```bash
git clone https://github.com/luciochen233/ClickMic.git
```

```bash
cd ClickMic && ./scripts/install-app.sh
```

脚本会把巧麦装进个人目录的“应用程序”文件夹并打开它。自己构建的版本没有 3D 遥控器和 3D 键盘，因为 3D 模型不开源；键盘会显示为平面图，其他功能都一样。

以后要更新时，在同一文件夹里先运行 `git pull`，再运行一次 `./scripts/install-app.sh`。

### 给另一台 Mac 使用

只构建，不安装。给 Intel Mac 用：

```bash
rustup target add x86_64-apple-darwin
```

```bash
RELEASE_VARIANT=intel ./scripts/build-app.sh
```

给另一台 Apple 芯片的 Mac 用：

```bash
./scripts/build-app.sh
```

然后把 `dist/ClickMic.app` 拷贝到另一台 Mac 的“应用程序”文件夹，在那里打开。第一次打开时可能会像下载的版本一样被 macOS 拦下。

### 权限

macOS 会请求以下权限。没有遥控器时，不需要蓝牙。

| 权限 | 用途 |
| --- | --- |
| 蓝牙 | 连接遥控器并接收它的声音 |
| 输入监控 | 读取遥控器按键；使用 Mac 麦克风时识别语音快捷键；对你添加的键盘，显示你按下的键，以及更改字母、数字和符号键 |
| 辅助功能 | 把你说的话输入到其他 App，向它们发送按键和快捷键，查找它们的输入框和滚动区域；使用其他语音输入工具时，为历史记录读取你说的话 |
| 麦克风 | 仅在使用 Mac 麦克风时需要 |
| 自动化（系统事件） | 仅用于切换浅色和深色模式的按键动作 |

较新的 macOS 给“辅助功能”换了名字：macOS 27.0 至 27.2 叫“设备控制和数据访问”，macOS 27.3 起叫“系统与 App 保护覆盖”。

### 签名

脚本不使用证书签名（即 ad hoc 签名），并使用固定的 App ID，这样重新构建后 macOS 仍会保留已允许的权限。代价是：如果这台 Mac 上有别的程序用同样的 ID 签名，macOS 可能会把它当成巧麦。如果你有签名证书，在命令前加上 `CODE_SIGN_IDENTITY="证书名称"` 就能避免这个问题。

下载的版本同样没有证书，但不使用固定的 App ID 规则，别的程序无法冒充它。因此更新后 macOS 会要求重新允许权限。

## 开始语音输入

1. 在巧麦的“语音输入”页，把“你的语音输入工具”设为“巧麦”。
2. 在你说的语言旁边点击“添加”。
3. 点击任何 App 的输入框，按住遥控器的语音键说话。松开后，文字会进入输入框。

设置向导会带你完成前两步。

| 语言 | 下载大小 |
| --- | --- |
| 简体中文、繁体中文 | 37 MB |
| 英语、西班牙语、巴西葡萄牙语 | 32 MB |
| 法语、德语 | 32 MB |
| 日语 | 39 MB |
| 韩语 | 38 MB |

同一行的语言会一起下载。第一次下载会多 6 MB，因为里面还有所有语言共用的部分。文件来自 GitHub 上的开源语音识别项目 [TinyASR](https://github.com/dkaraush/tinyasr)；GitHub 不能用时，改从 Hugging Face 下载。下载后，不联网也能语音输入。在同一页可以删除语言。

说话时，文字显示在屏幕底部；松开按键后，文字会进入输入框。在“文字怎么显示”下面选择一种方式：

- **边说边显示：** 每个字马上就能看到，最后几个字可能还会变。
- **每次停顿后显示：** 停顿片刻，刚说的那一段就会出现，通常错字更少。

在“人名和专有词”下面，可以添加巧麦应该认识的词。如果某个词总是写错，把错的写法也填上，巧麦会替换它。

在 Apple 芯片的 Mac 上，可以选择**识别引擎**：

| 识别引擎 | 说明 |
| --- | --- |
| TinyASR | 使用上表中的语言。能听出你说的是哪一种，也会留意你添加的词。 |
| Apple Speech | macOS 26 或更高版本自带。语言由 macOS 从 Apple 下载，没有 App 需要时会自动删除。一次用一种语言。你添加的词会在文字完成后替换。 |
| Qwen3-ASR | 通常错字更少，一句话里夹着几种语言也能听懂。所有语言只需从 Hugging Face 下载一次，共 1.88 GB，占用内存更多，速度更慢。每次停顿后显示文字。它会留意你最近添加的大约 40 个词。 |
| Cohere Transcribe 2 nano | 所有语言只需从 Hugging Face 下载一次，共 506 MB。速度快，会去掉“嗯”“呃”这样的语气词；拿不准时，优先写成你添加的词。 |
| Cohere Transcribe 2 | 和 nano 一样，但错字更少。所有语言只需下载一次，共 1.55 GB，占用约 1.8 GB 内存。说英语时，还会参考你最近添加的 50 个词。 |

## 虚拟麦克风

只有让其他 App 通过巧麦收音时才需要它，例如其他语音输入工具或通话。巧麦把你的声音送到虚拟麦克风，App 从那里收音。请安装其中一个：

- **[BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole)**：免费的音频驱动，自带安装程序，最省事。
- **ClickMic 驱动**：由 BlackHole 源码构建，显示为名叫 ClickMic 的 USB 设备，适合会忽略虚拟设备的 App。

构建并安装 ClickMic 驱动：

```bash
./scripts/build-virtual-mic-driver.sh
```

```bash
./scripts/install-virtual-mic-driver.sh
```

如果给 Intel Mac 使用，请在第一条命令前加上 `RELEASE_VARIANT=intel`，再把整个项目文件夹拷贝到那台 Mac，在那里运行第二条命令。

安装驱动时，Mac 的声音会中断片刻。

然后在两处选择它：巧麦“连接”页的“虚拟麦克风”，以及另一个 App 的麦克风设置。那个 App 可能会联网，请查看它自己的隐私政策。

App 总能收到声音：按住遥控器语音键时是遥控器，其他时候是**备用麦克风**，可以选择 Mac 上的任何麦克风。不需要手动切换。有 App 通过虚拟麦克风收音时，备用麦克风会自动开启，App 停止收音后自动关闭。使用巧麦自己的语音输入时也一样，所以通话和录音时也可以选择虚拟麦克风。在较早版本的 macOS 上，需要手动开启备用麦克风。

要移除 ClickMic 驱动，请运行 `./scripts/uninstall-virtual-mic-driver.sh`。

## 你的数据

所有数据都保存在这台 Mac 上：

- 设置、统计和你的词语：`com.luciochen.clickmic` 的 macOS 偏好设置。可以把设置导出为 `.clickmic` 文件，也可以再导入。
- 历史记录和你添加的语言：`~/Library/Application Support/ClickMic`。开启历史记录后才会开始保存。使用其他语音输入工具时，还要添加 App。
- 日志：`~/Library/Logs/ClickMic`，纯文本。日志里有时间、你按下的遥控器按键及其动作、你配合巧麦使用的 App 的 ID 、音频设备的名称、你说的是哪种语言，以及每次说了多少字。日志里没有你说的话和输入的内容。旧日志七天后移到废纸篓，日志较多时会更早移走。

## 参与开发

见 [CONTRIBUTING.md](CONTRIBUTING.md)（英文）。编程 AI 可以按它一步步操作，并自己检查结果。

## 许可与致谢

巧麦基于 HD838A 的 SayAll 修改而来。

本项目以 [GNU 通用公共许可证 v3.0](LICENSE.md) 发布。版权和修改说明见 [COPYRIGHT.md](COPYRIGHT.md)，其他使用到的项目见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

下载版本和截图中的 3D 遥控器和 3D 键盘除外：它们不开源，保留所有权利。你可以通过运行巧麦来使用它们，详见 [COPYRIGHT.md](COPYRIGHT.md#3d-remotes)（英文）。

巧麦与 SayAll 和小米没有关联，也未获得它们的认可。“小米”商标归其权利人所有。
