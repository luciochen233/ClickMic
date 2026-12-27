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

按住遥控器的语音键说话，语音输入工具就会把它变成文字。

巧麦免费、开源，不用注册账号。你的声音、文字和设置都留在这台 Mac 上。语音输入工具可能会联网，请查看它自己的隐私政策。

## 功能

- **遥控器收音。** 把遥控器的麦克风声音送进虚拟麦克风，只要语音输入工具可以选择麦克风就能使用。
- **备用麦克风。** 遥控器不在手边时使用 Mac 的麦克风：可手动开启、仅在有 App 收音时开启（需要较新的 macOS），或始终开启。使用后两种方式时，按下遥控器语音键会切换到遥控器。
- **自定义按键。** 除语音键外，每个按键的单击、双击和长按都能设置动作：键盘按键、快捷键、打开 App、滚动、移动鼠标指针。点击 3D 遥控器上的按键，或从全部按键的表格里选择。
- **App。** 用遥控器直接跳到某个 App 的输入框，或滚动它的页面。
- **历史记录。** 可以保存你说的话和录音，只针对你添加的 App。
- **9 种语言。** 简体中文、繁体中文、英语、日语、韩语、德语、法语、西班牙语和巴西葡萄牙语。借助 AI 就能[添加新的语言](Translations/README.md)（英文说明），不用写代码。

## 截图

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/zh-Hans/button.png" alt="3D 遥控器上选中了确定键，旁边是动作列表"><br>点击遥控器上的按键，设置单击、双击和长按时做什么。</td>
    <td width="50%"><img src="docs/screenshots/zh-Hans/connection.png" alt="深色模式下的“连接”页和 3D 遥控器"><br>查看遥控器状态，选择虚拟麦克风（图为深色模式）。</td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/zh-Hans/voice.png" alt="“语音输入”页和试用输入框"><br>选择语音输入工具和语音快捷键，然后试一试。</td>
    <td width="50%"><img src="docs/screenshots/zh-Hans/statistics.png" alt="“使用统计”页和使用日历"><br>查看按键次数和说话时长。</td>
  </tr>
</table>

截图中的数据为示例。

## 准备

使用巧麦需要：

- 搭载 Apple 芯片、macOS 14 或更高版本的 Mac；或 macOS 13 或更高版本的 Intel Mac
- 可选：小米蓝牙遥控器 2（RC001）或 2 Pro（RC003）。没有遥控器时，巧麦使用 Mac 的麦克风，以后可以再添加遥控器。
- 语音输入工具，例如 Typeless、Vokie 或千问输入法
- 一个[虚拟麦克风](#虚拟麦克风)

## 安装

1. 安装一个[虚拟麦克风](#虚拟麦克风)。
2. 从[最新版本](https://github.com/luciochen233/ClickMic/releases/latest)下载巧麦。Apple 芯片（M1 或更新）的 Mac 选 **apple-silicon**，Intel Mac 选 **intel**。在苹果菜单 >“关于本机”里可以看到是哪一种。
3. 打开下载的文件，把 ClickMic 拖到“应用程序”。
4. 打开巧麦。它没有 Apple 的证书签名，所以第一次会被 macOS 拦下。请前往“系统设置”>“隐私与安全性”（macOS 27.3 中叫“隐私与安全”），滚动到下方，点击“仍要打开”。

随后由设置向导引导你完成权限设置；如果有遥控器，还会完成配对和语音测试。

更新时，先退出巧麦，再下载新版本并替换旧的。设置会保留。新版本也会被 macOS 拦下一次，权限需要重新允许；如果列表里已经有巧麦，请先把它移除。

### 自己构建

需要一台搭载 Apple 芯片的 Mac 和 Xcode 27 或更高版本。测试时使用的是 Xcode 27.3，它需要 macOS 26.6 或更高版本。先打开一次 Xcode，让它完成自己的初始设置。然后打开“终端”，依次运行下面两条命令，下载源码、构建并安装：

```bash
git clone https://github.com/luciochen233/ClickMic.git
```

```bash
cd ClickMic && ./scripts/install-app.sh
```

脚本会把巧麦装进个人目录的“应用程序”文件夹并打开它。自己构建的版本没有 3D 遥控器，因为 3D 模型不开源；其他功能都一样。

以后要更新时，在同一文件夹里先运行 `git pull`，再运行一次 `./scripts/install-app.sh`。

### 给另一台 Mac 使用

只构建，不安装。给 Intel Mac 用：

```bash
RELEASE_VARIANT=intel ./scripts/build-app.sh
```

给另一台 Apple 芯片的 Mac 用：

```bash
./scripts/build-app.sh
```

然后把 `dist/ClickMic.app` 拷贝到另一台 Mac 的“应用程序”文件夹，在那里打开。第一次打开时可能会像下载的版本一样被 macOS 拦下。

### 权限

macOS 会请求以下权限。没有遥控器时，只需要输入监控和麦克风。

| 权限 | 用途 |
| --- | --- |
| 蓝牙 | 连接遥控器并接收它的声音 |
| 输入监控 | 读取遥控器按键；使用 Mac 麦克风时识别语音快捷键 |
| 辅助功能 | 向其他 App 发送按键和快捷键，查找它们的输入框和滚动区域，以及为历史记录读取你说的话 |
| 麦克风 | 仅在使用 Mac 麦克风时需要 |
| 自动化（系统事件） | 仅用于切换浅色和深色模式的按键动作 |

较新的 macOS 给“辅助功能”换了名字：macOS 27.0 至 27.2 叫“设备控制和数据访问”，macOS 27.3 起叫“系统与 App 保护覆盖”。

### 签名

脚本不使用证书签名（即 ad hoc 签名），并使用固定的 App ID，这样重新构建后 macOS 仍会保留已允许的权限。代价是：如果这台 Mac 上有别的程序用同样的 ID 签名，macOS 可能会把它当成巧麦。如果你有签名证书，在命令前加上 `CODE_SIGN_IDENTITY="证书名称"` 就能避免这个问题。

下载的版本同样没有证书，但不使用固定的 App ID 规则，别的程序无法冒充它。因此更新后 macOS 会要求重新允许权限。

## 虚拟麦克风

巧麦把遥控器的声音送到虚拟麦克风，语音输入工具从那里收音。请安装其中一个：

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

然后在两处选择它：巧麦“连接”页的“虚拟麦克风”，以及语音输入工具的麦克风设置。要移除 ClickMic 驱动，请运行 `./scripts/uninstall-virtual-mic-driver.sh`。

## 你的数据

所有数据都保存在这台 Mac 上：

- 设置和统计：`com.luciochen.clickmic` 的 macOS 偏好设置。可以把设置导出为 `.clickmic` 文件，也可以再导入。
- 历史记录：`~/Library/Application Support/ClickMic`。开启历史记录并添加 App 后才会开始保存。
- 日志：`~/Library/Logs/ClickMic`，纯文本。日志里有时间、你按下的遥控器按键及其动作、你配合巧麦使用的 App 的 ID 和音频设备的名称，但没有你说的话或输入的内容。旧日志七天后移到废纸篓，日志较多时会更早移走。

## 参与开发

见 [CONTRIBUTING.md](CONTRIBUTING.md)（英文）。编程 AI 可以按它一步步操作，并自己检查结果。

## 许可与致谢

巧麦基于 HD838A 的 SayAll 修改而来。

本项目以 [GNU 通用公共许可证 v3.0](LICENSE.md) 发布。版权和修改说明见 [COPYRIGHT.md](COPYRIGHT.md)，其他使用到的项目见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

下载版本和截图中的 3D 遥控器除外：它们不开源，保留所有权利。你可以通过运行巧麦来使用它们，详见 [COPYRIGHT.md](COPYRIGHT.md#3d-remotes)（英文）。

巧麦与 SayAll 和小米没有关联，也未获得它们的认可。“小米”商标归其权利人所有。
