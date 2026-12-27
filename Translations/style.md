# Writing rules

Write for someone who has never used a computer tool like this. Words come from `glossary.json`: one thing has one name.

## Every language

- Say what the person can do or what happens for them, not how the app works inside.
- One idea per sentence. Leave out every word that is not needed.
- Say what is so, once. These patterns sound like a machine wrote them, so do not use them:
  - “not X, and not Y either”: “No text is saved, and no recordings either.” → “Turn it on, then add apps.”
  - “X, not Y”, “X instead of Y”: “Choose hold to talk, not press to start.” → “Choose hold to talk.”
  - a promise that nobody asked for: “ClickMic never changes other apps.” “Your settings stay as they are.” → leave it out.
  - slogans: “Speak wirelessly. Control instantly.” → leave it out.
- A privacy fact is one short positive sentence with “only”: “Only what you say in apps you added is saved.”
- Keep each placeholder exactly as it is: `%1$@`, `%2$d`, `%{accessibility}`. Keep `**` and `\n` too. `%1$@` and `%2$@` may change places.
- Write numbers from a placeholder so that they work for 1 and for 100: “Entries: %1$@” instead of “%1$@ entries”, if the language needs different forms.
- Name a button, page or option exactly as it appears in the app or in macOS.
- `[max 14]` in a comment is the most letters there is room for. `[quotes some.key]` means that the text must contain the text of that key, word for word.
- Translate the meaning, not the words. It must sound as if it was written in that language.
- Speak to the person the way Apple does in that language: 你 in Simplified Chinese, 你 in Traditional Chinese, です/ます in Japanese, polite -요 or -습니다 in Korean, “tú” in Spanish, “vous” in French, “du” in German, “você” in Brazilian Portuguese.
- Use Apple's capital letters, quotation marks and punctuation for the language.

## English

| Rule | Before | After |
| --- | --- | --- |
| **Buttons, menu items, actions, page titles and section titles: Title Case**, as in macOS. Small words (a, an, the, and, or, to, of, in, on, at, for, by) stay small unless first or last, or part of the verb (Turn On). | Recheck voice button | Check Voice Button Again |
| **Everything else: only the first word gets a capital letter.** This includes switches, setting names, status lines, hints, errors, and any title that is a sentence or a question. | Some Settings Were Skipped During Import | Some settings were not imported |
| **Full stop** after every full sentence in hints and errors. None on titles, buttons, switches, setting names or short statuses. | Pair it, then press one button to check that it works | Pair it, then press one button to check that it works. |
| **Buttons start with a verb** and have 1 to 4 words. Add “…” only if a window with more choices opens. | Voice Input Settings | Open Voice Typing |
| **Switches say what happens when they are on.** No “Allow”, no question. | Allow Rapid Repeated Presses | Run the action on every quick press |
| **Status lines: 1 to 4 words**, one state. Use “…” while something is going on. | Confirming functional status; not marked normal until confirmed. | Checking the buttons… |
| **Hints: one or two short sentences**, about 15 words each. Say what it does for the person. | Learning results fill the controls and are kept across relaunches, so they still show as learned. | Click Save to use the new times. |
| **Errors: what does not work, then what to do.** No inner details, no error names. | The remote returned an invalid voice capability response | The remote’s microphone is not working. Reconnect the remote. |
| **Everyday words.** No HID, ATVV, UUID, Core Audio, codec, transport, service, subscription, configuration. | Unable to open the Core Audio output unit | Could not use the virtual microphone. Choose it again. |
| **Say “you” and “your”.** ClickMic is “ClickMic”, never “we” or “I”. No blame, no “please”, no “sorry”. | Import failed: the configuration file is invalid | Could not import. Choose a file that you exported from ClickMic. |
| **No short forms:** is not, do not, could not. | Couldn’t copy the link | Could not copy the link |
| **Numbers from 2 up as digits**, a space before the unit, “–” for ranges, no space before %. | Try three buttons | Try 3 Buttons |
| **Curly quotation marks “ ”** around the name of a button, switch or option to find on the screen. Pages have a capital letter and no quotation marks. A path uses “>”. | select Retry Button Detection | Click “Check Again” on the Connection page. |

Remote buttons and keys are **pressed**, things on the screen are **clicked**.

## 简体中文

| 规则 | 修改前 | 修改后 |
| --- | --- | --- |
| **短句、口语、日常词。** 一句只说一件事，不写“尚未”“均”“该”“若”“进行”。 | 设备已连接，当前应当可用的按键和语音功能均正常。 | 遥控器已连接，可以使用。 |
| **直接说是什么，只说一遍。** 不写“不……也不……”“不是……而是……”“从不”“绝不”“不受影响”，不加没人问的保证，不写口号。 | 现在不保存文字，也不保存录音。开启后，再添加 App。 | 先开启，再添加 App。 |
| **按钮用动词开头**，2 到 6 个字，不加“请”，不加句号。 | 前往权限页面 | 打开权限设置 |
| **标题、开关、设置名称、状态**不加句号；提示和报错的完整句子都加句号。 | 只需几步，每一步都会当场检查 | 只需几步，每一步都会马上检查。 |
| **开关写开启后的效果。** | 允许连续快速按 | 每次快速按下都执行动作 |
| **状态用“正在…”加省略号**，不写“……中”。省略号只写一个“…”。 | 状态确认中 | 正在检查… |
| **报错先说什么不能用，再说怎么做。** 不写内部原因。 | 遥控器语音通知订阅未生效 | 遥控器的麦克风不能用。请重新连接遥控器。 |
| **不用技术词**：HID、ATVV、UUID、CoreAudio、编码、协议、订阅、映射、配置。 | 遥控器语音键已硬件映射为 Fn | 按住语音键就等于按住 Fn |
| **称呼用“你”**，不用“您”，也不写“用户”。不责怪对方，不道歉。 | 仅在用户没有手动改选的情况下恢复 | 如果你没有改过，就会自动恢复 |
| **“请”只用在需要对方动手解决问题时**，一段最多一个。 | 请退出或暂停键盘、鼠标或设备映射工具，再点“重新检测按键” | 请先退出其他键盘或鼠标工具，再点击“重新检查”。 |
| **按钮、页面、选项的名称都用弯引号“ ”**，不用「」。路径写成“系统设置”>“键盘”。 | 可在按键页的「打开 App」里选择它 | 可以在“按键”页的“打开 App”里选择它 |
| **中文与英文、数字之间空一格**，标点旁边不空。苹果自己的名称也照此写：系统与 App 保护覆盖。 | 打开自定义 APP | 打开其他 App |
| **标点用全角**（，。：；？！），并列用“、”，范围用“–”。**数字用阿拉伯数字**，单位用中文，% 前面不空格。 | 试三个按键 | 试 3 个按键 |

遥控器按键和键盘用**按**，屏幕上的按钮用**点击**。单击、双击、长按只说遥控器。
