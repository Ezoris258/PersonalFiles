# 年龄查询 · 三版本说明

`final` 目录里有三个可以直接运行的成品：初版、V+ 原版和 V+ 0.2。三个都是单文件 `.cmd` 交付，不需要把源码、加密密钥或其他脚本一起复制；运行时依赖 Windows 自带的 PowerShell 和 WPF，不需要联网或安装第三方运行库。

三个成品彼此独立，不要同时运行：它们的界面可以同时打开，但后面的守护、弹窗、系统策略和清理会互相干扰。`age_query_vplus.cmd` 和 `age_query_v+0.2.cmd` 更共享同一套启动项名称和工作进程标记，同时跑时一个 `-Stop` 会把另一套也停掉。

## 一、先看这张表

| 成品 | 可以怎么称呼 | 封装方式 | 主要特点 |
| --- | --- | --- | --- |
| `age_query.cmd` | 初版、V1 | 加密封装的单文件 `.cmd` | 保留最初的整蛊流程：无限弹出“关不掉吧”，守护只反复结束任务管理器。逻辑最简单，没有 V+ 的倒计时、任务栏隐藏和注册表策略。 |
| `age_query_vplus.cmd` | V+ 原版 | 加密封装的单文件 `.cmd` | 完整的 V+ 行为：实际年龄倒计时、过渡 30 次、最终提示；守护会隐藏任务栏并阻止从任务栏重新打开任务管理器。 |
| `age_query_v+0.2.cmd` | V+ 0.2 | 双层密码学装箱的单文件 `.cmd` | 用户侧行为和 V+ 原版一致，内部改用两层压缩、掩码、AES-256-CBC 和 HMAC-SHA256，并增加变量名和控制流混淆，提高静态分析、直接修改载荷的门槛。 |

如果只想体验最初版，用 `age_query.cmd`；想要完整的 V+ 功能，优先用 `age_query_v+0.2.cmd`，它在命令行版本里保护层更厚。`age_query_vplus.cmd` 是 V+ 功能的基准版，也方便对照排查行为。

## 二、运行环境

- Windows 10 或 Windows 11，系统需要自带 WPF（`PresentationFramework`、`PresentationCore`、`WindowsBase`）以及可用的 PowerShell。
- 本项目在当前 Windows 11 环境用 PowerShell 7 构建和实测；脚本声明兼容 PowerShell 5.1 及以上。
- 三个 `.cmd` 都优先使用 PowerShell 7，找不到 `pwsh.exe` 时回退到系统自带的 `powershell.exe`。它们不需要联网，也不依赖额外的第三方运行库。
- 初版、V+ 原版和 V+ 0.2 的区别主要在功能范围和封装保护层；V+ 原版与 V+ 0.2 的行为来自同一份 `vplus\age_query.ps1` 明文源。

## 三、共同的查询界面

1. 双击成品 `.cmd`，不用输入参数。稍等片刻会打开一个 Vista Aero 风格的“年龄查询”窗口。
2. 在“年龄(A)”输入框输入整数，可以点“查询(Q)”，也可以直接按回车；点“清空(C)”会清掉输入并回到还没查询的界面。
3. 合法范围是 `0` 到 `2147483647`。空输入、负数、小数、字母、超出范围的大数都会被拒绝，输入框标红并显示“请输入 0-2147483647 之间的整数。”，不会触发后面的流程。
4. 输入合法时，结果卡片显示“你的年龄是 N 岁。”，同时出现礼炮彩带和结果提示。只有成功查询之后，程序才会把实际输入的年龄交给对应的 Payload。
5. 查询窗口关闭之后，已经启动的弹窗和守护进程不会自己退出，需要显式执行 `-Stop`（见第六节）。如果只想看界面、验证输入和礼炮，不想真的启动后续流程，加 `-TestMode` 即可。

`-TestMode` 和 `-Stop` 都是程序参数，不是窗口里的按钮。对 `.cmd` 成品，在“命令提示符”或 Win+R 里写文件名加参数。例如：

```bat
:: 只测试界面，查询成功后不启动 Payload
age_query_v+0.2.cmd -TestMode
age_query_vplus.cmd -TestMode
age_query.cmd -TestMode

:: 完整清理对应版本
age_query_v+0.2.cmd -Stop
age_query_vplus.cmd -Stop
age_query.cmd -Stop
```

如果当前目录不是成品所在目录，就把文件名换成带引号的完整路径。

## 四、三个版本分别做了什么

### 1. 初版：`age_query.cmd`

初版把原来用 VBS 弹窗的脚本改写成了 PowerShell + WPF：查询界面、输入校验、结果卡片和礼炮都保留了，外面再封装成单个加密的 `.cmd`。它保留了最初的整蛊逻辑，但不包含后来 V+ 增加的那些功能。

- 第一次合法查询后启动 `-Payload`，它会在当前用户的开机启动项写入值名 `VbsGuard`，同时隐藏启动一个 `-Guard` 守护进程。
- 守护进程每 100 毫秒检查一次任务管理器，发现 `taskmgr` 就结束掉，所以初版主要只能挡任务管理器。
- Payload 自身进入无限循环，反复用 WScript.Shell 弹出标题为 “Windows Script Host”的对话框，内容始终是“关不掉吧”。没有倒计时，也没有会变化的阶段文案。
- 初版不会隐藏任务栏，不关闭注册表编辑器，不干预 `cmd.exe`，也不会写 `DisableCMD` 或 `DisableRegistryTools` 策略。
- `-Stop` 会结束属于初版的 Payload、守护进程，并删除 `VbsGuard` 启动项；`-Uninstall` 只删除启动项，不结束正在运行的进程。

初版与 V+ 的启动项名称不同，但初版守护只认识任务管理器，V+ 守护会处理其他 `cmd` 窗口，同时运行会让两种逻辑打架，所以仍然建议一次只运行一个版本。

### 2. V+ 原版：`age_query_vplus.cmd`

V+ 原版是功能最完整的命令行分支。界面仍然先走同一个 Vista 风格查询窗口，合法查询成功后才进入下面的连续流程。

**弹窗文案和点击次数**

内置的起始年龄默认是 18，正常从界面查询时会传入实际填写的 N（`0` 到 `2147483647`，所以极端大数也会按传入值计数）。弹窗标题是 “Windows Script Host”，只有阶段变化，没有“关闭后自动停”的分支。

| 阶段 | 显示文字 | 怎样进入下一阶段 |
| --- | --- | --- |
| 倒计时（Countdown） | `查询结果已经出来啦：你今年 N 岁。` | 每点一次“确定”，年龄减 1；显示到 1 之后再点一次，进入过渡。 |
| 过渡（Transition） | `关不掉了吧？再试试？` | 在这个文案上每确认一次累计一次，累计满 30 次进入最终阶段。 |
| 最终（Final） | `再点也没用哦~` | 文本不再变化，之后无论点多少次“确定”都保持最终提示。 |

举个短例子：查询年龄为 2 时，依次会看到“你今年 2 岁。”、“你今年 1 岁。”，再确认一次变成“关不掉了吧？再试试？”；在这个过渡文案上确认第 30 次后显示“再点也没用哦~”。

**守护、任务栏和系统策略**

- 启动项写入 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 下的 `VbsGuardVPlus`；Payload 和 Guard 都带自己的进程标记，Guard 只处理它那一套进程，不会把初版的 `VbsGuard` 当成自己。
- Guard 会持续隐藏所有任务栏窗口并把弹窗设为置顶；任务栏即使被重新显示也会很快被再次隐藏，所以从 Windows 11 任务栏右键菜单里打开任务管理器也会被拦住。这是修复“右键任务栏直接关掉弹窗、在新版 Win11 还能从任务栏菜单打开任务管理器”之后的行为。
- Guard 会结束 `taskmgr.exe`、`regedit.exe` 以及不属于 V+ 自身的 `cmd.exe` 进程。运行期间，你另外打开的普通命令提示符窗口也会被关掉，这是设计行为，不是单独报错。
- 写入当前用户策略作为附加拦截：`HKCU\Software\Policies\Microsoft\Windows\System` 的 `DisableCMD = 2`（禁用命令提示符）以及 `HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\System` 的 `DisableRegistryTools = 1`（禁用注册表编辑器）。写入前会把原来的策略值和 `Command Processor\AutoRun` 备份到 `%LOCALAPPDATA%\AgeQueryVPlus\policy-backup.json`，并尝试写入 `AutoRun = exit` 作为兜底。
- 注册表策略属于“尽力而为”：受限账户可能没有权限写某个策略键，这时写入会被静默跳过，但 Guard 仍在运行并负责关掉相关进程。因此不要以为没有策略键就等于 V+ 没启动，真正结束要看第六节的 `-Stop`。

**清理参数**

`-Stop` 是完整停止：结束全部 V+ 工作进程，删除 `VbsGuardVPlus` 启动项，恢复被改动的任务栏显示、注册表策略、`AutoRun` 和备份，然后退出。`-Uninstall` 只删除启动项并恢复策略，不会结束当前活着的 Payload、Guard，所以不想让它再弹时请用 `-Stop`。`-Payload -Age N` 是内部的直接启动入口，用来跳过界面直接指定起始年龄；普通使用不需要手动调用 `-Guard` 或 `-Payload`。

### 3. V+ 0.2：`age_query_v+0.2.cmd`

V+ 0.2 的行为就是上一节的 V+：相同的查询界面、实际年龄倒计时、过渡 30 次、最终文案、任务栏守卫、进程清理和 `-Stop` 恢复逻辑。它和 V+ 原版共用同一份 `vplus\age_query.ps1` 明文源，所以两个文件不要同时运行，它们的启动项名、进程标记、备份目录都相同。

区别在封装层。构建器 `obfuscated\build_v02.ps1` 把 PowerShell 源做成两层嵌套的“压缩 → 掩码 → 加密 → 认证”结构：

- GZip 压缩后先做循环异或掩码，再用 AES-256-CBC 加密；加密和认证密钥由独立随机主密钥通过 HMAC-SHA256 派生。
- 标签先于解密校验，外层和内层各有一套密码学材料；外层还有动态生成的变量名、拆分的常量以及分段拼接的引导代码。
- 随机密钥和 IV 每次构建都重新生成，因此同一份源码每次构建的成品哈希都会变化；当前交付文件的哈希见文末。
- 静态打开文件看不到明文 PowerShell，只有 PowerShell 运行时按阶段解包；调试用的 `AQ2_TRACE`、`AQ2_DUMP_DIR` 只供构建排查，正常使用不要设置。

它的定位是“在 V+ 完整功能外层再加一层提高静态分析、直接修改载荷门槛的保护”，并没有增加新的弹窗阶段或新的系统改动。

## 五、参数速查

| 参数 | 初版 `.cmd` | V+ 原版 / V+ 0.2 | 作用 |
| --- | --- | --- | --- |
| 不带参数 | 支持 | 支持 | 打开 Vista 风格查询窗口；合法查询后自动启动自己的 Payload。 |
| `-TestMode` | 支持 | 支持 | 只走界面、校验、结果卡片和礼炮，不写启动项、不启动 Payload 或 Guard。 |
| `-Stop` | 支持 | 支持 | 强制结束本版本的界面、Payload、Guard 进程并清理启动项；V+ 系还会恢复任务栏、策略、`AutoRun` 和备份。 |
| `-Uninstall` | 删除 `VbsGuard` 启动项 | 删除 `VbsGuardVPlus` 启动项并恢复策略 | 只清理启动项和相关策略，不结束当前正在跑的进程。 |
| `-Age N` | 不提供 | 配合 `-Payload` 使用，N 默认 18 | 指定 Payload 倒计时的起始年龄，范围 `0` 到 `2147483647`。 |
| `-Payload`、`-Guard` | 内部入口 | 内部入口 | 分别启动弹窗循环和守护循环，由 Query 自动拉起，正常不要手动单独运行。 |

## 六、停止、恢复和常见情况

**最直接的方式**：打开命令提示符或 Win+R，执行对应成品的 `-Stop`。初版用 `age_query.cmd -Stop`；V+ 系用 `age_query_vplus.cmd -Stop` 或 `age_query_v+0.2.cmd -Stop`。如果要从 PowerShell 调用 `.cmd`，先看下一段的说明，最好用显式 `cmd.exe` 启动它，避免中间多出一层被 Guard 当成无关命令提示符结束掉。

**V+ 运行中不方便开命令提示符**：V+ 的 `AutoRun=exit` 或 `DisableCMD` 会让交互式 `cmd.exe` 打不开，Guard 还会关掉不属于 V+ 的普通 `cmd.exe` 窗口。但 PowerShell 窗口不会被它结束，按 Win+R 输入 `powershell` 可以打开一个，然后在里面用显式 `cmd.exe` 启动成品自己的 `-Stop`（直接 `& '...\age_query_vplus.cmd' -Stop` 可能多出中间层，不推荐）：

```powershell
$file = 'D:\PersonalFiles\age_query_source\final\age_query_v+0.2.cmd'
Start-Process cmd.exe -ArgumentList ('/d /c ""' + $file + '" -Stop"') -WindowStyle Hidden
```

把 `$file` 换成要停的 `.cmd` 完整路径（例如 V+ 原版就填 `age_query_vplus.cmd` 的路径）即可。V+ 的 `-Stop` 会自行隐藏运行，完成后检查任务栏是否恢复、启动项是否已删即可。

**为什么有的窗口关不掉**：查询主窗口点右上角关闭只是关掉查询窗口，已经启动的 Payload 弹窗和 Guard 会在后台继续，直到执行对应版本的 `-Stop`。过渡阶段和最终阶段的确定按钮不会关闭弹窗，只会推进阶段或保持最终文案。

**右键任务栏或任务管理器**：V+ 和 V+ 0.2 会持续隐藏任务栏，包含 Windows 11 任务栏右键菜单能打开任务管理器的那条路径；这不是靠“把窗口设置为不可关闭”实现的，而是 Guard 反复隐藏任务栏并清理 `taskmgr`、`regedit`、无关 `cmd`。初版不做这些，只能每 0.1 秒结束任务管理器。

**启动项和备份分别在哪里**：初版只看 `HKCU:\Software\Microsoft\Windows\CurrentVersion\Run` 的 `VbsGuard`；V+ 系看同一个键的 `VbsGuardVPlus`。V+ 的原始策略备份在 `%LOCALAPPDATA%\AgeQueryVPlus\policy-backup.json`，`-Stop` 后会清掉。若想确认是否还有本项目的进程，最稳的是直接运行对应版本的 `-Stop` 并观察返回和任务栏状态，不要只凭某个注册表键是否存在判断。

**多个版本同时跑过**：先分别对各版本执行一次 `-Stop`；V+ 原版与 V+ 0.2 共享工作标记，但恢复策略和任务栏以最后一次 `-Stop` 为准，全部停完后再看任务栏、`HKCU:\...\Run` 下的两个值以及备份文件是否已清空。

## 七、验证记录摘要

| 成品 | 已验证内容 |
| --- | --- |
| `age_query.cmd` | 界面、合法/非法查询、结果与礼炮、初版 Payload/Guard 行为及加密单文件打包。 |
| `age_query_vplus.cmd` | 查询与礼炮、实际年龄倒计时、过渡 30 次后进入最终文案、Guard 的进程与任务栏行为、任务栏右键与 Win11 任务管理器打开路径修复、`-Stop` 清理恢复。 |
| `age_query_v+0.2.cmd` | 继承 V+ 全部行为；UIAutomation 实测 TestMode 只有 1 个界面工作进程；正常查询后恰好 3 个工作进程（界面、Payload、Guard），任务栏隐藏，`-Stop` 后工作进程清空、任务栏恢复、启动项和备份清理。静态层数和各阶段解密也做了构建侧校验。 |

## 八、源码和重新构建

成品在 `final\`，开发用源码和构建器在上一级目录。改行为时改明文源再重建，不要直接编辑加密后的 `.cmd`。

```text
age_query_source/
├─ age_query.ps1              V1 明文 PowerShell + WPF 源
├─ age_query.cmd              开发用的 V1 包装启动器
├─ build_single.ps1           V1 构建脚本
├─ vplus/
│  ├─ age_query.ps1           V+ 明文源，也是 V+ 0.2 的输入源
│  ├─ age_query.cmd           V+ 开发用包装启动器
│  └─ build_single.ps1        V+ 原版构建脚本
├─ obfuscated/
│  └─ build_v02.ps1           V+ 0.2 双层装箱构建器
└─ final/
   ├─ age_query.cmd
   ├─ age_query_vplus.cmd
   ├─ age_query_v+0.2.cmd
   └─ README.md
```

- 根目录和 `vplus\` 下的 `build_single.ps1` 分别把对应明文源封装成加解密加载器；`obfuscated\build_v02.ps1` 默认读 `vplus\age_query.ps1` 和 `final\age_query_vplus.cmd` 的启动头，输出 `final\age_query_v+0.2.cmd`。
- 最早的 VBS 原件保留在 `D:\PersonalFiles\vbs\点击即送10086原石.vbs`，它不属于 `final\` 的三版本交付，也不依赖本项目运行。`age_query_source\final\` 里只放上述三个成品和本说明。

## 九、成品校验值

以下 SHA-256 对应写这份说明时的三个文件，可用于确认复制或构建后的文件是否一致。重新运行任何构建器都会生成新的随机密钥或封装，V+ 0.2 的哈希会变化，这是正常现象。

| 文件 | 大小（字节） | SHA-256 |
| --- | ---: | --- |
| `age_query.cmd` | 22743 | `8D05882D707CF2E02C05EBE3FB620B74CBE67E4CCD486B3C19CF34E6AB61F7AD` |
| `age_query_vplus.cmd` | 30881 | `C987DA15C43CE45ACF2F422CBFC410301485E0E7FE444E5A6D97E26B03D6B6C5` |
| `age_query_v+0.2.cmd` | 31734 | `E9A64CF284F2078E4B54226F93F6DA188F64296FE232993DB8461198C5CABBA4` |
