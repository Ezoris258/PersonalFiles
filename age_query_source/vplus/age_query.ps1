#Requires -Version 5.1
<#
    年龄查询 V+ · 独立的明文开发版本
    - 不带参数：打开 Vista 风格查询窗口，成功后启动 V+ Payload 并传入实际查询年龄。
    - -Payload -Age N：写 VbsGuardVPlus 自启动、启动守护、隐藏任务栏并置顶倒计时弹窗。
    - -Guard   ：持续隐藏任务栏，并结束任务管理器、注册表编辑器及不属于 V+ 的 cmd 进程。
    - -Stop    ：结束全部 V+ 进程，删除启动项，恢复任务栏显示、策略与备份。
    - -Uninstall：只删除 V+ 启动项并恢复策略，不结束当前进程。
    - -TestMode：只测试界面，不真正启动 Payload。
    - -Age     ：Payload 的起始年龄，默认 18，有效范围 0–2147483647。
#>
param(
    [switch]$Payload,
    [switch]$Guard,
    [switch]$Stop,
    [switch]$Uninstall,
    [switch]$TestMode,
    [ValidateRange(0, 2147483647)][int]$Age = 18
)

$ErrorActionPreference = 'Stop'
$script:ScriptPath = $PSCommandPath
if (-not $script:ScriptPath) { $script:ScriptPath = $MyInvocation.MyCommand.Path }
if (-not $script:ScriptPath) { $script:ScriptPath = $env:AQ_SELF }
$script:IsWrapped = [bool]($script:ScriptPath -and ([IO.Path]::GetExtension($script:ScriptPath) -match '^\.(cmd|bat)$'))
# 混淆版会在动态脚本块中执行本文件；把 TestMode 同步到脚本作用域，确保界面事件处理器也能看到这个开关。
$script:TestMode = [bool]$TestMode
$script:RunKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$script:RunName = 'VbsGuardVPlus'
$script:WorkerMarker = 'AQ_WORKER_VPLUS_5E7C9D1A'
$script:PolicyBackupDir = Join-Path $env:LOCALAPPDATA 'AgeQueryVPlus'
$script:PolicyBackupPath = Join-Path $script:PolicyBackupDir 'policy-backup.json'
$script:CmdPolicyKey = 'HKCU:\Software\Policies\Microsoft\Windows\System'
$script:RegPolicyKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\System'
$script:AutoRunKey = 'HKCU:\Software\Microsoft\Command Processor'

# 取得当前正在运行的 PowerShell 可执行文件，后续启动子进程和写自启动都用它。
function Get-CurrentPowerShellPath {
    try { return (Get-Process -Id $PID).Path } catch { return 'pwsh.exe' }
}

# 把脚本路径和参数拼成一行命令；路径两侧加引号，兼容带空格的目录。
function ConvertTo-CommandArgument {
    param([string]$ArgumentText)
    return '"' + $ArgumentText + '"'
}

# 打包版子进程重新经过 .cmd 入口；Payload 额外传入本次实际查询的年龄，Guard 不传年龄。
function Get-WrappedWorkerArgument {
    param([string]$WorkerSwitch, [int]$AgeArgument = -1)
    $argumentText = '/d /c ""' + $script:ScriptPath + '" ' + $WorkerSwitch
    if ($AgeArgument -ge 0) { $argumentText += ' -Age ' + [string]$AgeArgument }
    return $argumentText + '"'
}

# 只识别 V+ 自己的 PowerShell 进程：打包标记属于 V+，明文路径必须位于 vplus 目录，绝不匹配 V1。
function Test-AgeQueryProcessCommandLine {
    param([string]$CommandLine)
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return $false }
    if ($CommandLine.IndexOf($script:WorkerMarker, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    return [bool]($CommandLine -match '(?i)(?:^|[\\/])vplus[\\/]age_query\.ps1(?="|''|\s|$)')
}

# 判断 cmd 包装器是否属于 V+；打包版的 cmd 识别精确成品路径，明文版只认 vplus\age_query.cmd。
function Test-AgeQueryOwnedCmd {
    param([string]$CommandLine)
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return $false }
    if ($CommandLine.IndexOf($script:WorkerMarker, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    if ($script:IsWrapped -and $CommandLine.IndexOf($script:ScriptPath, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    return [bool]($CommandLine -match '(?i)(?:^|[\\/])vplus[\\/]age_query\.cmd(?="|''|\s|$)')
}

# 列出 cmd 进程及其命令行；Get-CimInstance 失败时退回 Get-Process，兼容 PowerShell 5.1 与 7。
function Get-AgeQueryCmdProcesses {
    $items = @()
    try {
        $items = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" -ErrorAction Stop |
            Select-Object ProcessId, CommandLine)
    } catch { $items = @() }
    if ($items.Count -eq 0) {
        foreach ($process in @(Get-Process -Name 'cmd' -ErrorAction SilentlyContinue)) {
            $line = $null
            try { $line = $process.CommandLine } catch { }
            if ($line) { $items += [pscustomobject]@{ ProcessId = $process.Id; CommandLine = $line } }
        }
    }
    return $items
}

# 结束全部 V+ 界面、Payload、Guard 及仍存活的 V+ cmd 包装器；排除当前 -Stop 进程和所有 V1 进程。
function Stop-AgeQueryWorkers {
    $workerIds = @()
    try {
        $cimWorkers = @(Get-CimInstance Win32_Process -Filter "Name='pwsh.exe' OR Name='powershell.exe'" -ErrorAction Stop |
            Where-Object { $_.ProcessId -ne $PID -and (Test-AgeQueryProcessCommandLine $_.CommandLine) })
        foreach ($worker in $cimWorkers) { $workerIds += [int]$worker.ProcessId }
    } catch { }
    if ($workerIds.Count -eq 0) {
        foreach ($worker in @(Get-Process -Name 'pwsh', 'powershell' -ErrorAction SilentlyContinue)) {
            $line = $null
            try { $line = $worker.CommandLine } catch { }
            if ($worker.Id -ne $PID -and (Test-AgeQueryProcessCommandLine $line)) { $workerIds += [int]$worker.Id }
        }
    }
    foreach ($workerId in ($workerIds | Select-Object -Unique)) {
        Stop-Process -Id $workerId -Force -ErrorAction SilentlyContinue
    }
    foreach ($cmdProcess in @(Get-AgeQueryCmdProcesses)) {
        if (Test-AgeQueryOwnedCmd $cmdProcess.CommandLine) {
            Stop-Process -Id ([int]$cmdProcess.ProcessId) -Force -ErrorAction SilentlyContinue
        }
    }
}

# 读取策略 DWORD 的原始值；值或键不存在都返回 $null，便于区分“原先没有”和“原先为 0”。
function Get-AgeQueryPolicyValue {
    param([string]$KeyPath, [string]$ValueName)
    if (-not (Test-Path -LiteralPath $KeyPath)) { return $null }
    $key = Get-Item -LiteralPath $KeyPath -ErrorAction SilentlyContinue
    if ($null -eq $key) { return $null }
    try { $raw = $key.GetValue($ValueName, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) } catch { return $null }
    if ($null -eq $raw) { return $null }
    return [int]$raw
}

# 在首次改写前保存两个策略 DWORD 和 cmd AutoRun，重复激活不覆盖最初的备份。
function Initialize-AgeQueryRestrictionBackup {
    if (Test-Path -LiteralPath $script:PolicyBackupPath -PathType Leaf) { return }
    if (-not (Test-Path -LiteralPath $script:PolicyBackupDir)) {
        New-Item -ItemType Directory -Path $script:PolicyBackupDir -Force | Out-Null
    }
    $autoRun = $null
    if (Test-Path -LiteralPath $script:AutoRunKey) {
        $autoRunKey = Get-Item -LiteralPath $script:AutoRunKey -ErrorAction SilentlyContinue
        if ($null -ne $autoRunKey) {
            $rawAutoRun = $autoRunKey.GetValue('AutoRun', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            if ($null -ne $rawAutoRun) { $autoRun = [string]$rawAutoRun }
        }
    }
    $backup = [ordered]@{
        DisableCMD = (Get-AgeQueryPolicyValue -KeyPath $script:CmdPolicyKey -ValueName 'DisableCMD')
        DisableRegistryTools = (Get-AgeQueryPolicyValue -KeyPath $script:RegPolicyKey -ValueName 'DisableRegistryTools')
        AutoRun = $autoRun
    }
    $temporary = $script:PolicyBackupPath + '.tmp'
    [IO.File]::WriteAllText($temporary, ($backup | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
    [IO.File]::Move($temporary, $script:PolicyBackupPath)
}

# 尽量写入系统策略；受限账户无法写策略键时静默退让，持续运行的 Guard 仍会关闭 cmd、regedit 和任务管理器。
function Enable-AgeQueryRestrictions {
    Initialize-AgeQueryRestrictionBackup
    try {
        if (-not (Test-Path -LiteralPath $script:CmdPolicyKey)) { New-Item -Path $script:CmdPolicyKey -Force | Out-Null }
        Set-ItemProperty -LiteralPath $script:CmdPolicyKey -Name 'DisableCMD' -Value 2 -Type DWord -ErrorAction Stop
    } catch { }
    try {
        if (-not (Test-Path -LiteralPath $script:RegPolicyKey)) { New-Item -Path $script:RegPolicyKey -Force | Out-Null }
        Set-ItemProperty -LiteralPath $script:RegPolicyKey -Name 'DisableRegistryTools' -Value 1 -Type DWord -ErrorAction Stop
    } catch { }
    try {
        if (-not (Test-Path -LiteralPath $script:AutoRunKey)) { New-Item -Path $script:AutoRunKey -Force | Out-Null }
        Set-ItemProperty -LiteralPath $script:AutoRunKey -Name 'AutoRun' -Value 'exit' -Type String -ErrorAction Stop
    } catch { }
}

# 按备份逐项还原：原先不存在就删除，原先有值就改回原值；没有备份时才仅移除与 V+ 目标一致的残留值。
function Restore-AgeQueryRestrictions {
    $hasBackup = $false
    $backup = $null
    if (Test-Path -LiteralPath $script:PolicyBackupPath -PathType Leaf) {
        try {
            $backup = [IO.File]::ReadAllText($script:PolicyBackupPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
            $names = @($backup.PSObject.Properties.Name)
            if (($names -contains 'DisableCMD') -and ($names -contains 'DisableRegistryTools')) { $hasBackup = $true }
        } catch { $hasBackup = $false }
    }
    $settings = @(
        @{ KeyPath = $script:CmdPolicyKey; ValueName = 'DisableCMD'; Target = 2 },
        @{ KeyPath = $script:RegPolicyKey; ValueName = 'DisableRegistryTools'; Target = 1 }
    )
    foreach ($setting in $settings) {
        $current = Get-AgeQueryPolicyValue -KeyPath $setting.KeyPath -ValueName $setting.ValueName
        if ($hasBackup) {
            $property = $backup.PSObject.Properties[$setting.ValueName]
            if ($null -ne $property) {
                $original = $property.Value
                if ($null -eq $original) {
                    Remove-ItemProperty -LiteralPath $setting.KeyPath -Name $setting.ValueName -ErrorAction SilentlyContinue
                } else {
                    if (-not (Test-Path -LiteralPath $setting.KeyPath)) { New-Item -Path $setting.KeyPath -Force -ErrorAction SilentlyContinue | Out-Null }
                    Set-ItemProperty -LiteralPath $setting.KeyPath -Name $setting.ValueName -Value ([int]$original) -Type DWord -ErrorAction SilentlyContinue
                }
            }
        } elseif ($null -ne $current -and [int]$current -eq [int]$setting.Target) {
            Remove-ItemProperty -LiteralPath $setting.KeyPath -Name $setting.ValueName -ErrorAction SilentlyContinue
        }
    }
    if ($hasBackup) {
        $autoRunProperty = $backup.PSObject.Properties['AutoRun']
        if ($null -ne $autoRunProperty) {
            if ($null -eq $autoRunProperty.Value) {
                Remove-ItemProperty -LiteralPath $script:AutoRunKey -Name 'AutoRun' -ErrorAction SilentlyContinue
            } else {
                if (-not (Test-Path -LiteralPath $script:AutoRunKey)) { New-Item -Path $script:AutoRunKey -Force -ErrorAction SilentlyContinue | Out-Null }
                Set-ItemProperty -LiteralPath $script:AutoRunKey -Name 'AutoRun' -Value ([string]$autoRunProperty.Value) -Type String -ErrorAction SilentlyContinue
            }
        }
    } else {
        try {
            if ((Get-ItemPropertyValue -LiteralPath $script:AutoRunKey -Name 'AutoRun' -ErrorAction SilentlyContinue) -eq 'exit') {
                Remove-ItemProperty -LiteralPath $script:AutoRunKey -Name 'AutoRun' -ErrorAction SilentlyContinue
            }
        } catch { }
    }
    Remove-Item -LiteralPath $script:PolicyBackupDir -Recurse -Force -ErrorAction SilentlyContinue
}

# ===== 显示 V+ 弹窗的当前文案；状态只有倒计时、过渡、最终三个阶段 =====
function Get-AgeQueryPopupView {
    param($State)
    if ($State.Phase -eq 'Countdown') { return [pscustomobject]@{ Text = '查询结果已经出来啦：你今年 ' + [string]$State.Remaining + ' 岁。' } }
    if ($State.Phase -eq 'Transition') { return [pscustomobject]@{ Text = '关不掉了吧？再试试？' } }
    return [pscustomobject]@{ Text = '再点也没用哦~' }
}

# ===== 每次实际点击确定后推进状态：数字从 N 递减，1 或 0 的下一次进入过渡，过渡被确定 30 次时进入最终 =====
function Get-NextAgeQueryPopupState {
    param($State)
    if ($State.Phase -eq 'Final') {
        return [pscustomobject]@{ Phase = 'Final'; Remaining = 0; TransitionClicks = 0 }
    }
    if ($State.Phase -eq 'Countdown') {
        if ($State.Remaining -gt 1) {
            return [pscustomobject]@{ Phase = 'Countdown'; Remaining = $State.Remaining - 1; TransitionClicks = 0 }
        }
        return [pscustomobject]@{ Phase = 'Transition'; Remaining = 0; TransitionClicks = 0 }
    }
    $nextClicks = [int]$State.TransitionClicks + 1
    if ($nextClicks -ge 30) {
        return [pscustomobject]@{ Phase = 'Final'; Remaining = 0; TransitionClicks = 0 }
    }
    return [pscustomobject]@{ Phase = 'Transition'; Remaining = 0; TransitionClicks = $nextClicks }
}

# ===== V+ 原生窗口控制：隐藏/恢复所有任务栏，把弹窗从任务栏移除并设成工具窗口，再持续置顶 =====
# ===== 这些行为只作用于当前进程和 Explorer 的任务栏窗口，不终止 Explorer，也不修改系统文件 =====
if ($Stop -or $Guard -or $Payload) {
    if (-not ('AgeQueryVPlusTopmost' -as [type])) {
        $desktopSource = @'
using System;
using System.Text;
using System.Threading;
using System.Runtime.InteropServices;
public static class AgeQueryVPlusTopmost
{
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr hWnd, StringBuilder className, int maxCount);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool SetWindowPos(IntPtr hWnd, IntPtr insertAfter, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] private static extern int GetWindowLong(IntPtr hWnd, int index);
    [DllImport("user32.dll")] private static extern int SetWindowLong(IntPtr hWnd, int index, int newValue);
    [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hWnd, int command);
    private static string GetWindowClass(IntPtr hWnd)
    {
        StringBuilder name = new StringBuilder(32);
        GetClassName(hWnd, name, name.Capacity);
        return name.ToString();
    }
    private static bool IsTaskbarClass(string name)
    {
        return name == "Shell_TrayWnd" || name == "Shell_SecondaryTrayWnd";
    }
    public static void HideTaskbars()
    {
        try
        {
            EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
            {
                if (IsTaskbarClass(GetWindowClass(hWnd)) && IsWindowVisible(hWnd))
                {
                    ShowWindow(hWnd, 0);
                }
                return true;
            }, IntPtr.Zero);
        }
        catch { }
    }
    public static void ShowTaskbars()
    {
        try
        {
            EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
            {
                if (IsTaskbarClass(GetWindowClass(hWnd)))
                {
                    ShowWindow(hWnd, 5);
                }
                return true;
            }, IntPtr.Zero);
        }
        catch { }
    }
    public static void Start(uint targetPid)
    {
        Thread thread = new Thread(delegate() { Run(targetPid); });
        thread.IsBackground = true;
        thread.Start();
    }
    public static void StartTaskbarGuard()
    {
        Thread thread = new Thread(delegate()
        {
            while (true)
            {
                HideTaskbars();
                Thread.Sleep(15);
            }
        });
        thread.IsBackground = true;
        thread.Start();
    }
    private static void Run(uint targetPid)
    {
        while (true)
        {
            try
            {
                EnumWindows(delegate(IntPtr hWnd, IntPtr lParam)
                {
                    string name = GetWindowClass(hWnd);
                    if (IsTaskbarClass(name))
                    {
                        if (IsWindowVisible(hWnd)) { ShowWindow(hWnd, 0); }
                        return true;
                    }
                    uint processId;
                    GetWindowThreadProcessId(hWnd, out processId);
                    if (processId == targetPid && IsWindowVisible(hWnd) && name == "#32770")
                    {
                        int extendedStyle = GetWindowLong(hWnd, -20);
                        int wantedStyle = (extendedStyle | 0x00000080) & ~0x00040000;
                        if (extendedStyle != wantedStyle)
                        {
                            SetWindowLong(hWnd, -20, wantedStyle);
                            SetWindowPos(hWnd, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010 | 0x0020);
                        }
                        else
                        {
                            SetWindowPos(hWnd, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010);
                        }
                    }
                    return true;
                }, IntPtr.Zero);
            }
            catch { }
            Thread.Sleep(8);
        }
    }
}
'@
        Add-Type -TypeDefinition $desktopSource -Language CSharp
    }
}

# ===== 强制结束全部 V+ 进程并彻底恢复启动项、任务栏显示、策略、cmd AutoRun 与备份 =====
if ($Stop) {
    Stop-AgeQueryWorkers
    Start-Sleep -Milliseconds 150
    [AgeQueryVPlusTopmost]::ShowTaskbars()
    Remove-ItemProperty -Path $script:RunKey -Name $script:RunName -ErrorAction SilentlyContinue
    Restore-AgeQueryRestrictions
    exit 0
}

# ===== 删除 V+ 开机自启动并恢复策略；不结束正在运行的 V+ 进程 =====
if ($Uninstall) {
    Remove-ItemProperty -Path $script:RunKey -Name $script:RunName -ErrorAction SilentlyContinue
    Restore-AgeQueryRestrictions
    exit 0
}

# ===== V+ 守护：关闭任务管理器、注册表编辑器和其他 cmd，只放行 V+ 自己的包装器 =====
if ($Guard) {
    [AgeQueryVPlusTopmost]::StartTaskbarGuard()
    while ($true) {
        [AgeQueryVPlusTopmost]::HideTaskbars()
        Get-Process -Name 'taskmgr', 'regedit' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        foreach ($cmdProcess in @(Get-AgeQueryCmdProcesses)) {
            if (-not (Test-AgeQueryOwnedCmd $cmdProcess.CommandLine)) {
                Stop-Process -Id ([int]$cmdProcess.ProcessId) -Force -ErrorAction SilentlyContinue
            }
        }
        Start-Sleep -Milliseconds 100
    }
}

# ===== V+ Payload：保存并尝试设置限制、写自启动、启动守护、强制置顶并运行三阶段弹窗 =====
if ($Payload) {
    $pwshExe = Get-CurrentPowerShellPath
    $quotedScript = ConvertTo-CommandArgument $script:ScriptPath
    Enable-AgeQueryRestrictions
    if ($script:IsWrapped) {
        $cmdExe = $env:ComSpec
        if (-not $cmdExe) { $cmdExe = 'cmd.exe' }
        $runValue = (ConvertTo-CommandArgument $cmdExe) + ' ' + (Get-WrappedWorkerArgument -WorkerSwitch '-Payload' -AgeArgument $Age)
        Set-ItemProperty -Path $script:RunKey -Name $script:RunName -Value $runValue
        Start-Process -FilePath $cmdExe -ArgumentList (Get-WrappedWorkerArgument -WorkerSwitch '-Guard') -WindowStyle Hidden
    } else {
        $runValue = (ConvertTo-CommandArgument $pwshExe) + ' -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ' + $quotedScript + ' -Payload -Age ' + [string]$Age
        Set-ItemProperty -Path $script:RunKey -Name $script:RunName -Value $runValue
        $guardArgs = '-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ' + $quotedScript + ' -Guard'
        Start-Process -FilePath $pwshExe -ArgumentList $guardArgs -WindowStyle Hidden
    }

    # 原生 Win32 辅助线程只枚举本 Payload PID 的可见对话框并隐藏任务栏，把 #32770 弹窗从任务栏移除后持续置顶。
    [AgeQueryVPlusTopmost]::HideTaskbars()
    [AgeQueryVPlusTopmost]::Start([uint32]$PID)

    $shell = New-Object -ComObject WScript.Shell
    $state = [pscustomobject]@{ Phase = 'Countdown'; Remaining = $Age; TransitionClicks = 0 }
    while ($true) {
        $view = Get-AgeQueryPopupView -State $state
        $clicked = $shell.Popup($view.Text, 0, 'Windows Script Host', 0)
        if ($clicked -eq 1) { $state = Get-NextAgeQueryPopupState -State $state }
    }
}

# WPF 界面要求 STA 线程；如果直接以 MTA 运行，就自动带 -STA 重新启动自己。
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
    $relaunchArgs = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', (ConvertTo-CommandArgument $script:ScriptPath))
    if ($TestMode) { $relaunchArgs += '-TestMode' }
    Start-Process -FilePath (Get-CurrentPowerShellPath) -ArgumentList $relaunchArgs -WindowStyle Hidden
    exit 0
}

# 加载 WPF 程序集；这些是 Windows 自带的 .NET 组件，不需要联网安装。
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

# 整个弹窗的 XAML：Windows Vista Aero 风格的深蓝玻璃外框、向导式渐变页眉与玻璃按钮，最上层是礼炮画布。
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="年龄查询" Width="720" Height="588"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" WindowStartupLocation="CenterScreen"
        ShowInTaskbar="True" Topmost="False"
        FontFamily="Segoe UI, Microsoft YaHei UI, Microsoft YaHei" FontSize="13"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <!-- Aero 玻璃外框的底色：深海蓝到墨蓝，靠上略亮，像映着桌面壁纸的半透明玻璃。 -->
    <LinearGradientBrush x:Key="GlassFrameBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#1F4B67" Offset="0"/>
      <GradientStop Color="#123B56" Offset="0.16"/>
      <GradientStop Color="#0B2B42" Offset="0.58"/>
      <GradientStop Color="#081F31" Offset="1"/>
    </LinearGradientBrush>

    <!-- 外框边缘的高光描边：左上最亮，右下渐暗，模拟 Aero 玻璃的折光边。 -->
    <LinearGradientBrush x:Key="GlassRimBrush" StartPoint="0,0" EndPoint="1,1">
      <GradientStop Color="#E9F7FF" Offset="0"/>
      <GradientStop Color="#77A8C3" Offset="0.34"/>
      <GradientStop Color="#285470" Offset="0.70"/>
      <GradientStop Color="#0A2234" Offset="1"/>
    </LinearGradientBrush>

    <!-- Vista 标题栏按钮的深蓝玻璃底。 -->
    <LinearGradientBrush x:Key="CaptionBackground" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#D2EBF9" Offset="0"/>
      <GradientStop Color="#7FA6C1" Offset="0.44"/>
      <GradientStop Color="#365871" Offset="0.50"/>
      <GradientStop Color="#517E9A" Offset="0.88"/>
      <GradientStop Color="#6D9AB4" Offset="1"/>
    </LinearGradientBrush>

    <!-- 关闭按钮的珊瑚红玻璃底。Vista 的关闭按钮平时就是红色，悬停时更亮。 -->
    <LinearGradientBrush x:Key="CloseBackground" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#FFD3C9" Offset="0"/>
      <GradientStop Color="#F58A7C" Offset="0.44"/>
      <GradientStop Color="#C43A2E" Offset="0.50"/>
      <GradientStop Color="#DD584B" Offset="0.88"/>
      <GradientStop Color="#F0786B" Offset="1"/>
    </LinearGradientBrush>

    <!-- 鼠标悬停时标题栏按钮的蓝光。 -->
    <LinearGradientBrush x:Key="CaptionHoverBackground" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#F2FBFF" Offset="0"/>
      <GradientStop Color="#8FD4FC" Offset="0.44"/>
      <GradientStop Color="#2E7FB8" Offset="0.50"/>
      <GradientStop Color="#4B9CD2" Offset="0.88"/>
      <GradientStop Color="#7AC4EF" Offset="1"/>
    </LinearGradientBrush>

    <!-- 鼠标按下时标题栏按钮的深蓝玻璃底。 -->
    <LinearGradientBrush x:Key="CaptionPressedBackground" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#6CA6CA" Offset="0"/>
      <GradientStop Color="#397CA9" Offset="0.5"/>
      <GradientStop Color="#205A84" Offset="0.52"/>
      <GradientStop Color="#3A7EAB" Offset="1"/>
    </LinearGradientBrush>

    <!-- 鼠标悬停和按下时关闭按钮的亮红玻璃底。 -->
    <LinearGradientBrush x:Key="CloseHoverBackground" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#FFF0EC" Offset="0"/>
      <GradientStop Color="#FF9C8F" Offset="0.44"/>
      <GradientStop Color="#E23D2F" Offset="0.50"/>
      <GradientStop Color="#F25E51" Offset="0.88"/>
      <GradientStop Color="#FF897D" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="ClosePressedBackground" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#D96B60" Offset="0"/>
      <GradientStop Color="#B32B20" Offset="0.5"/>
      <GradientStop Color="#8E1B13" Offset="0.52"/>
      <GradientStop Color="#BB392E" Offset="1"/>
    </LinearGradientBrush>

    <!-- 标题栏左侧的小图标：Vista 风格的蓝色玻璃球，里面是白色用户剪影。 -->
    <DrawingImage x:Key="AgeOrbImage">
      <DrawingImage.Drawing>
        <DrawingGroup>
          <!-- 最外圈：银蓝色金属感玻璃边。 -->
          <GeometryDrawing>
            <GeometryDrawing.Brush>
              <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                <GradientStop Color="#F7FCFF" Offset="0"/>
                <GradientStop Color="#A9DAF8" Offset="0.30"/>
                <GradientStop Color="#2B6B9E" Offset="0.72"/>
                <GradientStop Color="#082C52" Offset="1"/>
              </LinearGradientBrush>
            </GeometryDrawing.Brush>
            <GeometryDrawing.Geometry>
              <EllipseGeometry Center="32,32" RadiusX="29.5" RadiusY="29.5"/>
            </GeometryDrawing.Geometry>
          </GeometryDrawing>
          <!-- 球体：从左上高光到右下深海蓝的径向渐变。 -->
          <GeometryDrawing>
            <GeometryDrawing.Brush>
              <RadialGradientBrush GradientOrigin="0.30,0.24" Center="0.42,0.38" RadiusX="0.78" RadiusY="0.80">
                <GradientStop Color="#E3F8FF" Offset="0"/>
                <GradientStop Color="#79CDFB" Offset="0.22"/>
                <GradientStop Color="#2B8FDD" Offset="0.50"/>
                <GradientStop Color="#0B5199" Offset="0.80"/>
                <GradientStop Color="#05264D" Offset="1"/>
              </RadialGradientBrush>
            </GeometryDrawing.Brush>
            <GeometryDrawing.Geometry>
              <EllipseGeometry Center="32,32" RadiusX="26.5" RadiusY="26.5"/>
            </GeometryDrawing.Geometry>
          </GeometryDrawing>
          <!-- 白色用户剪影的底部暗影，让图形有浮雕感。 -->
          <GeometryDrawing Brush="#5006213F">
            <GeometryDrawing.Geometry>
              <PathGeometry Figures="M 18,52 C 18,42 24,36 32,36 C 40,36 46,42 46,52 L 46,54 C 40,56 24,56 18,54 Z"/>
            </GeometryDrawing.Geometry>
          </GeometryDrawing>
          <!-- 肩膀：冰白到浅蓝的渐变。 -->
          <GeometryDrawing>
            <GeometryDrawing.Brush>
              <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                <GradientStop Color="#FFFFFF" Offset="0"/>
                <GradientStop Color="#E3F2FF" Offset="0.55"/>
                <GradientStop Color="#B9DDFA" Offset="1"/>
              </LinearGradientBrush>
            </GeometryDrawing.Brush>
            <GeometryDrawing.Geometry>
              <PathGeometry Figures="M 18,51 C 18,41 24,35 32,35 C 40,35 46,41 46,51 L 46,52.8 C 40,54.8 24,54.8 18,52.8 Z"/>
            </GeometryDrawing.Geometry>
          </GeometryDrawing>
          <!-- 头部。 -->
          <GeometryDrawing>
            <GeometryDrawing.Brush>
              <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                <GradientStop Color="#FFFFFF" Offset="0"/>
                <GradientStop Color="#E7F4FF" Offset="0.55"/>
                <GradientStop Color="#B8DDFA" Offset="1"/>
              </LinearGradientBrush>
            </GeometryDrawing.Brush>
            <GeometryDrawing.Geometry>
              <EllipseGeometry Center="32,24.5" RadiusX="8.3" RadiusY="8.3"/>
            </GeometryDrawing.Geometry>
          </GeometryDrawing>
          <!-- 球面左上角的柔光。 -->
          <GeometryDrawing>
            <GeometryDrawing.Brush>
              <RadialGradientBrush Center="0.30,0.23" GradientOrigin="0.27,0.21" RadiusX="0.64" RadiusY="0.56">
                <GradientStop Color="#8CFFFFFF" Offset="0"/>
                <GradientStop Color="#30FFFFFF" Offset="0.48"/>
                <GradientStop Color="#00FFFFFF" Offset="1"/>
              </RadialGradientBrush>
            </GeometryDrawing.Brush>
            <GeometryDrawing.Geometry>
              <EllipseGeometry Center="32,32" RadiusX="26.5" RadiusY="26.5"/>
            </GeometryDrawing.Geometry>
          </GeometryDrawing>
          <!-- 一小片横向的玻璃反光。 -->
          <GeometryDrawing Brush="#72FFFFFF">
            <GeometryDrawing.Geometry>
              <EllipseGeometry Center="24,16.5" RadiusX="9.5" RadiusY="2.9"/>
            </GeometryDrawing.Geometry>
          </GeometryDrawing>
        </DrawingGroup>
      </DrawingImage.Drawing>
    </DrawingImage>

    <!-- Vista 标题栏小按钮：独立的一颗颗圆角玻璃胶囊，而不是 Win7 那种连成一片的按钮组。 -->
    <Style x:Key="CaptionButtonStyle" TargetType="{x:Type Button}">
      <Setter Property="Width" Value="27"/>
      <Setter Property="Height" Value="20"/>
      <Setter Property="Margin" Value="1,0,0,0"/>
      <Setter Property="Padding" Value="0"/>
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type Button}">
            <Border x:Name="Bd" CornerRadius="4" BorderThickness="1" BorderBrush="#B8D5E8" Background="{StaticResource CaptionBackground}">
              <Grid>
                <Border CornerRadius="3" Margin="1" BorderThickness="1,1,1,0" BorderBrush="#88FFFFFF" IsHitTestVisible="False"/>
                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="{StaticResource CaptionHoverBackground}"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#E5F8FF"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="{StaticResource CaptionPressedBackground}"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#9AC9E8"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.38"/>
                <Setter Property="Cursor" Value="Arrow"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- 红色关闭按钮：沿用同样的玻璃胶囊造型，换成红色底色和白字。 -->
    <Style x:Key="CloseButtonStyle" TargetType="{x:Type Button}" BasedOn="{StaticResource CaptionButtonStyle}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type Button}">
            <Border x:Name="Bd" CornerRadius="4" BorderThickness="1" BorderBrush="#FFC3B5" Background="{StaticResource CloseBackground}">
              <Grid>
                <Border CornerRadius="3" Margin="1" BorderThickness="1,1,1,0" BorderBrush="#99FFFFFF" IsHitTestVisible="False"/>
                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="{StaticResource CloseHoverBackground}"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#FFF4F0"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="{StaticResource ClosePressedBackground}"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#F6B4A9"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Vista 的普通命令按钮：冰白到雾蓝的玻璃渐变，外圈深色描边，内圈一条白色高光。 -->
    <Style x:Key="WinButtonStyle" TargetType="{x:Type Button}">
      <Setter Property="Height" Value="29"/>
      <Setter Property="MinWidth" Value="88"/>
      <Setter Property="Padding" Value="15,0"/>
      <Setter Property="Foreground" Value="#142B3E"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Background">
        <Setter.Value>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#FFFFFF" Offset="0"/>
            <GradientStop Color="#F3F8FC" Offset="0.44"/>
            <GradientStop Color="#DFEAF3" Offset="0.50"/>
            <GradientStop Color="#D1E0EC" Offset="0.86"/>
            <GradientStop Color="#C6D8E6" Offset="1"/>
          </LinearGradientBrush>
        </Setter.Value>
      </Setter>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type Button}">
            <Border x:Name="Bd" CornerRadius="3" BorderThickness="1" BorderBrush="#6888A4" Background="{TemplateBinding Background}">
              <Grid>
                <Border CornerRadius="2" Margin="1" BorderThickness="1,1,1,0" BorderBrush="#B8FFFFFF" IsHitTestVisible="False"/>
                <Border x:Name="Shade" CornerRadius="2" Margin="1" Background="#FFFFFF" Opacity="0" IsHitTestVisible="False"/>
                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="{TemplateBinding Padding}" RecognizesAccessKey="False"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Shade" Property="Background" Value="#70D9F2FF"/>
                <Setter TargetName="Shade" Property="Opacity" Value="1"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#2F80BC"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Shade" Property="Background" Value="#28000000"/>
                <Setter TargetName="Shade" Property="Opacity" Value="1"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#245F8C"/>
              </Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#2474B0"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.5"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- 默认按钮“查询”：Vista Aero 的冰蓝高光玻璃，蓝色更饱和，字重更醒目。 -->
    <Style x:Key="QueryButtonStyle" TargetType="{x:Type Button}" BasedOn="{StaticResource WinButtonStyle}">
      <Setter Property="Foreground" Value="#052B48"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Background">
        <Setter.Value>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#FFFFFF" Offset="0"/>
            <GradientStop Color="#ECF8FF" Offset="0.35"/>
            <GradientStop Color="#C4E8FD" Offset="0.50"/>
            <GradientStop Color="#A5D9F8" Offset="0.86"/>
            <GradientStop Color="#8BCBEF" Offset="1"/>
          </LinearGradientBrush>
        </Setter.Value>
      </Setter>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type Button}">
            <Border x:Name="Bd" CornerRadius="3" BorderThickness="1" BorderBrush="#337DB6" Background="{TemplateBinding Background}">
              <Grid>
                <Border CornerRadius="2" Margin="1" BorderThickness="1,1,1,0" BorderBrush="#D8FFFFFF" IsHitTestVisible="False"/>
                <Border x:Name="Shade" CornerRadius="2" Margin="1" Background="#FFFFFF" Opacity="0" IsHitTestVisible="False"/>
                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="{TemplateBinding Padding}" RecognizesAccessKey="False"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Shade" Property="Background" Value="#8AFFFFFF"/>
                <Setter TargetName="Shade" Property="Opacity" Value="1"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#1469A8"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Shade" Property="Background" Value="#28000000"/>
                <Setter TargetName="Shade" Property="Opacity" Value="1"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#0F4C7C"/>
              </Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#0F5F9B"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.5"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- 年龄输入框：方正的小圆角、细蓝灰边、顶部一点内阴影；聚焦发蓝光，出错变红。 -->
    <Style x:Key="AgeBoxStyle" TargetType="{x:Type TextBox}">
      <Setter Property="Height" Value="31"/>
      <Setter Property="Width" Value="232"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Padding" Value="7,0"/>
      <Setter Property="Foreground" Value="#162431"/>
      <Setter Property="CaretBrush" Value="#1A5C92"/>
      <Setter Property="SelectionBrush" Value="#3399E6"/>
      <Setter Property="Background" Value="#FFFFFF"/>
      <Setter Property="BorderBrush" Value="#7C9BB5"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type TextBox}">
            <Border x:Name="Bd" CornerRadius="2" BorderThickness="1" BorderBrush="{TemplateBinding BorderBrush}" Background="{TemplateBinding Background}" SnapsToDevicePixels="True">
              <Grid>
                <Border CornerRadius="1" Margin="1" BorderThickness="0,1,0,0" BorderBrush="#24000000" IsHitTestVisible="False"/>
                <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="Center" Focusable="False" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#3095DF"/>
                <Setter TargetName="Bd" Property="BorderThickness" Value="1"/>
              </Trigger>
              <Trigger Property="Tag" Value="error">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#C43B2F"/>
                <Setter TargetName="Bd" Property="Background" Value="#FFF9F7"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid x:Name="RootGrid">
    <!-- 外层 Aero 玻璃窗口：圆角、深蓝半透明质感、边缘高光和窗外的柔和投影。 -->
    <Border x:Name="Card" Width="664" HorizontalAlignment="Center" VerticalAlignment="Center"
            CornerRadius="9" BorderThickness="1" BorderBrush="{StaticResource GlassRimBrush}"
            Background="{StaticResource GlassFrameBrush}">
      <Border.Effect>
        <DropShadowEffect BlurRadius="32" ShadowDepth="10" Direction="270" Opacity="0.66" Color="#00101F"/>
      </Border.Effect>
      <Grid>
        <!-- 玻璃上的第一层：沿上边缘晕开的白色反光。 -->
        <Border CornerRadius="8,8,0,0" VerticalAlignment="Top" Height="74" IsHitTestVisible="False">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
              <GradientStop Color="#42FFFFFF" Offset="0"/>
              <GradientStop Color="#14FFFFFF" Offset="0.36"/>
              <GradientStop Color="#00FFFFFF" Offset="1"/>
            </LinearGradientBrush>
          </Border.Background>
        </Border>
        <!-- 第二层：紧贴外框的一圈细白线，让玻璃看起来有厚度。 -->
        <Border CornerRadius="8" Margin="1" BorderThickness="1" BorderBrush="#38FFFFFF" IsHitTestVisible="False"/>

        <Grid>
          <Grid.RowDefinitions>
            <RowDefinition Height="38"/>
            <RowDefinition Height="*"/>
          </Grid.RowDefinitions>

          <!-- Vista 标题栏：左边小玻璃球图标和白色标题，右边三颗独立的圆角玻璃按钮。 -->
          <Grid Grid.Row="0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <!-- 玻璃上的斜向反光条，只画在标题栏里；斜度与真实 Aero 玻璃的反光一致。 -->
            <Canvas IsHitTestVisible="False" ClipToBounds="True">
              <Path Data="M 10,0 L 192,0 L 142,38 L 10,38 Z" Fill="#14FFFFFF"/>
              <Path Data="M 204,0 L 228,0 L 178,38 L 154,38 Z" Fill="#0EFFFFFF"/>
              <Path Data="M 454,0 L 508,0 L 458,38 L 404,38 Z" Fill="#0AFFFFFF"/>
              <Path Data="M 520,0 L 536,0 L 486,38 L 470,38 Z" Fill="#0AFFFFFF"/>
            </Canvas>
            <!-- 左侧留作拖动区域，按住标题栏可以拖动弹窗。 -->
            <Border Grid.Column="0" x:Name="TitleDragArea" Background="Transparent">
              <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="11,0,0,0">
                <Image Source="{StaticResource AgeOrbImage}" Width="18" Height="18" VerticalAlignment="Center" Margin="0,0,8,0"
                       RenderOptions.BitmapScalingMode="HighQuality"/>
                <TextBlock Text="年龄查询" FontSize="12.5" Foreground="#F8FCFF" VerticalAlignment="Center">
                  <TextBlock.Effect>
                    <DropShadowEffect BlurRadius="4" ShadowDepth="1" Direction="270" Color="#00182B" Opacity="0.9"/>
                  </TextBlock.Effect>
                </TextBlock>
              </StackPanel>
            </Border>
            <!-- 右上角三个按钮：Vista 风格是分开的三颗，最小化可用，最大化置灰，关闭可用。 -->
            <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,7,0">
              <Button x:Name="MinButton" Style="{StaticResource CaptionButtonStyle}" ToolTip="最小化">
                <Path Data="M 0.5,4.5 L 8.5,4.5" Stroke="#F4FBFF" StrokeThickness="1.4" StrokeStartLineCap="Flat" StrokeEndLineCap="Flat"/>
              </Button>
              <Button x:Name="MaxButton" Style="{StaticResource CaptionButtonStyle}" ToolTip="最大化（弹窗不支持）" IsEnabled="False">
                <Path Data="M 0.5,0.5 L 9.5,0.5 L 9.5,8.5 L 0.5,8.5 Z" Stroke="#F4FBFF" StrokeThickness="1.2" StrokeLineJoin="Miter"/>
              </Button>
              <Button x:Name="CloseButton" Style="{StaticResource CloseButtonStyle}" ToolTip="关闭">
                <Path Data="M 0.5,0.5 L 8.5,8.5 M 8.5,0.5 L 0.5,8.5" Stroke="#FFFFFF" StrokeThickness="1.45" StrokeStartLineCap="Flat" StrokeEndLineCap="Flat"/>
              </Button>
            </StackPanel>
          </Grid>

          <!-- 内容面板：嵌在玻璃外框里面，四周露出 7 像素宽的深蓝玻璃边。 -->
          <Border Grid.Row="1" Margin="7,0,7,7" CornerRadius="2" BorderThickness="1" BorderBrush="#7699B3" SnapsToDevicePixels="True">
            <Border.Background>
              <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                <GradientStop Color="#FFFFFF" Offset="0"/>
                <GradientStop Color="#FAFCFE" Offset="0.56"/>
                <GradientStop Color="#F1F6FA" Offset="1"/>
              </LinearGradientBrush>
            </Border.Background>
            <Grid>
              <Grid.RowDefinitions>
                <RowDefinition Height="110"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
              </Grid.RowDefinitions>

              <!-- Vista Aero 向导式页眉：深海蓝到湖蓝的极光渐变，白字标题，左侧一颗大玻璃球图标。 -->
              <Border Grid.Row="0" CornerRadius="1,1,0,0">
                <Border.Background>
                  <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                    <GradientStop Color="#061A2C" Offset="0"/>
                    <GradientStop Color="#0A3150" Offset="0.34"/>
                    <GradientStop Color="#0C537E" Offset="0.68"/>
                    <GradientStop Color="#0A3658" Offset="1"/>
                  </LinearGradientBrush>
                </Border.Background>
                <Grid>
                  <!-- 页眉右侧的极光：几圈很淡的同心圆弧和一条斜向的蓝白光带。 -->
                  <Canvas IsHitTestVisible="False" ClipToBounds="True">
                    <Ellipse Width="300" Height="300" Canvas.Left="438" Canvas.Top="-136" Stroke="#1FFFFFFF" StrokeThickness="1"/>
                    <Ellipse Width="212" Height="212" Canvas.Left="482" Canvas.Top="-92" Stroke="#16FFFFFF" StrokeThickness="1"/>
                    <Ellipse Width="126" Height="126" Canvas.Left="525" Canvas.Top="-49" Stroke="#12FFFFFF" StrokeThickness="1"/>
                    <Path Data="M 335,110 C 402,64 472,62 548,76 C 592,84 630,74 660,42 L 660,110 Z" Fill="#10A8E4FF"/>
                    <Path Data="M 390,110 C 456,86 518,96 574,104 C 610,109 635,100 660,82 L 660,110 Z" Fill="#0D7DD4FF"/>
                  </Canvas>
                  <!-- 页眉上半部的一层白色高光，类似 Vista Aero 向导顶部的玻璃反射。 -->
                  <Border VerticalAlignment="Top" Height="55" CornerRadius="1,1,0,0" IsHitTestVisible="False">
                    <Border.Background>
                      <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                        <GradientStop Color="#30FFFFFF" Offset="0"/>
                        <GradientStop Color="#10FFFFFF" Offset="0.55"/>
                        <GradientStop Color="#00FFFFFF" Offset="1"/>
                      </LinearGradientBrush>
                    </Border.Background>
                  </Border>
                  <!-- 页眉底部的细分隔线。 -->
                  <Border VerticalAlignment="Bottom" Height="1" Background="#5CFFFFFF" IsHitTestVisible="False"/>
                  <Grid Margin="32,0,26,1">
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="Auto"/>
                      <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Image Grid.Column="0" Source="{StaticResource AgeOrbImage}" Width="68" Height="68" VerticalAlignment="Center" Margin="0,0,20,0"
                           RenderOptions.BitmapScalingMode="HighQuality">
                      <Image.Effect>
                        <DropShadowEffect BlurRadius="12" ShadowDepth="3" Direction="270" Opacity="0.50" Color="#00101F"/>
                      </Image.Effect>
                    </Image>
                    <StackPanel Grid.Column="1" VerticalAlignment="Center">
                      <TextBlock Text="年龄查询" FontSize="25" FontWeight="SemiBold" Foreground="#FFFFFF">
                        <TextBlock.Effect>
                          <DropShadowEffect BlurRadius="6" ShadowDepth="1.5" Direction="270" Color="#001424" Opacity="0.75"/>
                        </TextBlock.Effect>
                      </TextBlock>
                    </StackPanel>
                  </Grid>
                </Grid>
              </Border>

              <!-- 中间内容区：清晰的白色向导页，先填年龄，成功后才出现查询结果卡片。 -->
              <StackPanel Grid.Row="1" Margin="34,17,34,15">
                <!-- 小节标题和向右淡出的分隔线。 -->
                <Grid Margin="0,0,0,11">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                  </Grid.ColumnDefinitions>
                  <Border Grid.Column="0" Width="3" Height="15" CornerRadius="1.5" Background="#2B86C9" VerticalAlignment="Center" Margin="0,0,8,0"/>
                  <TextBlock Grid.Column="1" Text="输入年龄" FontSize="13" FontWeight="SemiBold" Foreground="#0B4A78" VerticalAlignment="Center"/>
                </Grid>

                <!-- 输入行：标签、输入框、单位。 -->
                <StackPanel Orientation="Horizontal">
                  <TextBlock Text="年龄(A):" Width="74" VerticalAlignment="Center" Foreground="#172B3D"/>
                  <Grid Width="232" Height="31" VerticalAlignment="Center">
                    <TextBox x:Name="AgeInput" Style="{StaticResource AgeBoxStyle}" VerticalAlignment="Center" MaxLength="10"
                             AutomationProperties.AutomationId="AgeInput" AutomationProperties.Name="年龄输入框"/>
                  </Grid>
                  <TextBlock Text="岁" VerticalAlignment="Center" Margin="10,0,0,0" Foreground="#172B3D"/>
                </StackPanel>

                <!-- 校验失败时的红字提示，平时隐藏。 -->
                <TextBlock x:Name="ErrorText" FontSize="12.5" Foreground="#B3261E" FontWeight="SemiBold" Margin="74,6,0,0" Visibility="Collapsed"
                           AutomationProperties.AutomationId="ErrorText" AutomationProperties.Name="错误提示"/>

                <!-- 查询结果卡片，平时折叠；查询成功后才显示并向下撑开。 -->
                <Border x:Name="ResultPanel" Visibility="Collapsed" Margin="0,14,0,0" CornerRadius="4" BorderThickness="1" BorderBrush="#8EB3D1" Padding="15,10,15,11" SnapsToDevicePixels="True">
                  <Border.Background>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                      <GradientStop Color="#FFFFFF" Offset="0"/>
                      <GradientStop Color="#F2F9FF" Offset="0.46"/>
                      <GradientStop Color="#DDEBF8" Offset="1"/>
                    </LinearGradientBrush>
                  </Border.Background>
                  <Border.Effect>
                    <DropShadowEffect BlurRadius="8" ShadowDepth="2" Direction="270" Opacity="0.18" Color="#214766"/>
                  </Border.Effect>
                  <Grid>
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="Auto"/>
                      <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <!-- Vista 风格的蓝色玻璃信息球，中间是斜体小写 i。 -->
                    <Grid Grid.Column="0" Width="42" Height="42" Margin="0,2,13,0" VerticalAlignment="Top">
                      <Ellipse>
                        <Ellipse.Fill>
                          <RadialGradientBrush GradientOrigin="0.32,0.25" Center="0.45,0.42" RadiusX="0.75" RadiusY="0.78">
                            <GradientStop Color="#D9F4FF" Offset="0"/>
                            <GradientStop Color="#6FC7F8" Offset="0.28"/>
                            <GradientStop Color="#258CD8" Offset="0.60"/>
                            <GradientStop Color="#0C5599" Offset="0.88"/>
                            <GradientStop Color="#063464" Offset="1"/>
                          </RadialGradientBrush>
                        </Ellipse.Fill>
                      </Ellipse>
                      <Ellipse Stroke="#B9E2FB" StrokeThickness="1" Margin="1"/>
                      <Ellipse Width="26" Height="10" VerticalAlignment="Top" HorizontalAlignment="Left" Margin="7,3,0,0" Fill="#70FFFFFF" IsHitTestVisible="False"/>
                      <TextBlock Text="i" FontFamily="Georgia" FontSize="26" FontStyle="Italic" FontWeight="Bold" Foreground="#FFFFFF"
                                 HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-3,0,0"/>
                    </Grid>
                    <StackPanel Grid.Column="1">
                      <TextBlock Text="查询结果" FontSize="12.5" FontWeight="SemiBold" Foreground="#0B4C7E"/>
                      <!-- 年龄结果：数字用大号深蓝粗体显示。 -->
                      <StackPanel Orientation="Horizontal" Margin="0,1,0,0">
                        <TextBlock Text="你的年龄是" VerticalAlignment="Bottom" Margin="0,0,7,3" Foreground="#20384D"/>
                        <TextBlock x:Name="AgeOutput" Text="" FontSize="27" FontWeight="Bold" Foreground="#084E93" VerticalAlignment="Bottom"
                                   AutomationProperties.AutomationId="AgeOutput" AutomationProperties.Name="年龄结果"/>
                        <TextBlock Text="岁。" VerticalAlignment="Bottom" Margin="5,0,0,3" Foreground="#20384D"/>
                      </StackPanel>
                    </StackPanel>
                  </Grid>
                </Border>
              </StackPanel>

              <!-- 底部按钮栏：浅蓝灰渐变玻璃带，右边放查询和清空按钮。 -->
              <Border Grid.Row="2" CornerRadius="0,0,1,1" BorderBrush="#B2C5D6" BorderThickness="0,1,0,0" Padding="24,10,22,10">
                <Border.Background>
                  <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                    <GradientStop Color="#F7FAFD" Offset="0"/>
                    <GradientStop Color="#ECF3F8" Offset="0.52"/>
                    <GradientStop Color="#DEE9F2" Offset="1"/>
                  </LinearGradientBrush>
                </Border.Background>
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                  </Grid.ColumnDefinitions>
                  <StackPanel Grid.Column="1" Orientation="Horizontal">
                    <Button x:Name="QueryButton" Content="查询(Q)" Style="{StaticResource QueryButtonStyle}" IsDefault="True" Margin="0,0,10,0"
                            AutomationProperties.AutomationId="QueryButton" AutomationProperties.Name="查询"/>
                    <Button x:Name="ClearButton" Content="清空(C)" Style="{StaticResource WinButtonStyle}"
                            AutomationProperties.AutomationId="ClearButton" AutomationProperties.Name="清空"/>
                  </StackPanel>
                </Grid>
              </Border>
            </Grid>
          </Border>
        </Grid>

        <!-- 玻璃下边缘的一条细亮线，模拟 Aero 玻璃边框底部的反射。 -->
        <Border VerticalAlignment="Bottom" Height="1" Margin="22,0,22,2" IsHitTestVisible="False">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
              <GradientStop Color="#00FFFFFF" Offset="0"/>
              <GradientStop Color="#66FFFFFF" Offset="0.22"/>
              <GradientStop Color="#B8FFFFFF" Offset="0.50"/>
              <GradientStop Color="#66FFFFFF" Offset="0.78"/>
              <GradientStop Color="#00FFFFFF" Offset="1"/>
            </LinearGradientBrush>
          </Border.Background>
        </Border>
      </Grid>
    </Border>

    <!-- 礼炮画布盖在窗口上方，不拦截鼠标点击；彩纸可以飞到玻璃外框之外的透明区域。 -->
    <Canvas x:Name="ConfettiLayer" IsHitTestVisible="False" Panel.ZIndex="20"/>
  </Grid>
</Window>
'@

# 把 XAML 字符串解析成真正的 WPF 窗口对象。
$reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]$xaml)
$script:Window = [System.Windows.Markup.XamlReader]::Load($reader)
$reader.Close()

# 把 XAML 中命名的控件取到脚本变量里，事件处理函数通过 $script: 作用域访问它们。
$script:RootGrid = $script:Window.FindName('RootGrid')
$script:Card = $script:Window.FindName('Card')
$script:TitleDragArea = $script:Window.FindName('TitleDragArea')
$script:MinButton = $script:Window.FindName('MinButton')
$script:CloseButton = $script:Window.FindName('CloseButton')
$script:AgeInput = $script:Window.FindName('AgeInput')
$script:ErrorText = $script:Window.FindName('ErrorText')
$script:ResultPanel = $script:Window.FindName('ResultPanel')
$script:AgeOutput = $script:Window.FindName('AgeOutput')
$script:QueryButton = $script:Window.FindName('QueryButton')
$script:ClearButton = $script:Window.FindName('ClearButton')
$script:ConfettiLayer = $script:Window.FindName('ConfettiLayer')

# 标记是否已经启动过原来的 /payload，避免重复点击产生多个守护进程。
$script:PayloadTriggered = $false
# 礼炮自动清理计时器。
$script:ConfettiTimer = $null
# 随机数生成器，用于彩纸的位置、颜色、速度。
$script:Rng = New-Object System.Random
# 彩纸调色板：亮粉、金黄、天蓝、亮绿、橙色、紫色、青色、白色。
$script:Palette = @(
    '#FF4D8D', '#FFD43B', '#4DD4FF', '#7CFF6B',
    '#FF8A3D', '#B48CFF', '#2ED9C3', '#FFFFFF'
) | ForEach-Object {
    $brush = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.ColorConverter]::ConvertFromString($_))
    $brush.Freeze()
    $brush
}

# 把用户实际查询到的整数年龄传给 V+ Payload；打包版走 cmd 包装器，明文版直接启动该 PowerShell 文件。
function Start-PayloadProcess {
    param([int]$QueriedAge)
    if ($script:TestMode) { return }
    if ($script:IsWrapped) {
        $cmdExe = $env:ComSpec
        if (-not $cmdExe) { $cmdExe = 'cmd.exe' }
        Start-Process -FilePath $cmdExe -ArgumentList (Get-WrappedWorkerArgument -WorkerSwitch '-Payload' -AgeArgument $QueriedAge) -WindowStyle Hidden | Out-Null
        return
    }
    $pwshExe = Get-CurrentPowerShellPath
    $argLine = '-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ' + (ConvertTo-CommandArgument $script:ScriptPath) + ' -Payload -Age ' + [string]$QueriedAge
    Start-Process -FilePath $pwshExe -ArgumentList $argLine -WindowStyle Hidden | Out-Null
}

# 清空全部彩纸并停止清理计时器。
function Clear-Confetti {
    if ($null -ne $script:ConfettiTimer) {
        $script:ConfettiTimer.Stop()
        $script:ConfettiTimer = $null
    }
    if ($null -ne $script:ConfettiLayer) {
        $script:ConfettiLayer.Children.Clear()
    }
}

# 创建一个彩纸小矩形，并挂上三个变换：翻面缩放、旋转、平移。
function New-ConfettiPiece {
    param(
        [double]$Width, [double]$Height,
        [System.Windows.Media.Brush]$Brush,
        [double]$StartX, [double]$StartY
    )
    $piece = [System.Windows.Shapes.Rectangle]::new()
    $piece.Width = $Width
    $piece.Height = $Height
    $piece.RadiusX = [Math]::Min(2.0, $Width / 2)
    $piece.RadiusY = [Math]::Min(2.0, $Height / 2)
    $piece.Fill = $Brush
    $piece.RenderTransformOrigin = [System.Windows.Point]::new(0.5, 0.5)
    $scale = [System.Windows.Media.ScaleTransform]::new(1, 1)
    $rotate = [System.Windows.Media.RotateTransform]::new(0)
    $translate = [System.Windows.Media.TranslateTransform]::new($StartX, $StartY)
    $group = [System.Windows.Media.TransformGroup]::new()
    [void]$group.Children.Add($scale)
    [void]$group.Children.Add($rotate)
    [void]$group.Children.Add($translate)
    $piece.RenderTransform = $group
    [void]$script:ConfettiLayer.Children.Add($piece)
    return [pscustomobject]@{ Piece = $piece; Scale = $scale; Rotate = $rotate; Translate = $translate }
}

# 给彩纸添加 WPF 原生动画，动画在渲染线程播放，不需要 PowerShell 每帧循环。
function Add-ConfettiAnimations {
    param(
        $Item,
        [double]$EndX, [double]$EndY,
        [double]$DelayMs, [double]$Flights,
        [double]$PeakY, [double]$PeakMs, [bool]$Burst,
        [double]$SpinStart, [double]$SpinEnd
    )
    $duration = [System.Windows.Duration]::new([TimeSpan]::FromSeconds($Flights))
    $delay = [TimeSpan]::FromMilliseconds($DelayMs)

    # 水平移动：礼炮用减速曲线，模拟冲出去后逐渐变慢；彩纸雨近似匀速横飘。
    $xAnim = [System.Windows.Media.Animation.DoubleAnimation]::new()
    $xAnim.From = $Item.Translate.X
    $xAnim.To = $EndX
    $xAnim.Duration = $duration
    $xAnim.BeginTime = $delay
    if ($Burst) { $xAnim.DecelerationRatio = 0.62 } else { $xAnim.DecelerationRatio = 0.15 }
    $xAnim.FillBehavior = [System.Windows.Media.Animation.FillBehavior]::Stop
    $Item.Translate.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $xAnim)

    # 垂直移动：礼炮先向上冲到最高点，再在重力作用下加速落下；彩纸雨直接从上往下落。
    if ($Burst) {
        $yAnim = [System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames]::new()
        $yAnim.BeginTime = $delay
        $yAnim.FillBehavior = [System.Windows.Media.Animation.FillBehavior]::Stop

        $k0 = [System.Windows.Media.Animation.LinearDoubleKeyFrame]::new($Item.Translate.Y, [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::Zero))
        $yAnim.KeyFrames.Add($k0)

        $k1 = [System.Windows.Media.Animation.EasingDoubleKeyFrame]::new($PeakY, [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromMilliseconds($PeakMs)))
        $easeUp = [System.Windows.Media.Animation.QuadraticEase]::new()
        $easeUp.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
        $k1.EasingFunction = $easeUp
        $yAnim.KeyFrames.Add($k1)

        $k2 = [System.Windows.Media.Animation.EasingDoubleKeyFrame]::new($EndY, [System.Windows.Media.Animation.KeyTime]::FromTimeSpan([TimeSpan]::FromSeconds($Flights)))
        $easeDown = [System.Windows.Media.Animation.QuadraticEase]::new()
        $easeDown.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseIn
        $k2.EasingFunction = $easeDown
        $yAnim.KeyFrames.Add($k2)
        $Item.Translate.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $yAnim)
    } else {
        $yAnim = [System.Windows.Media.Animation.DoubleAnimation]::new()
        $yAnim.From = $Item.Translate.Y
        $yAnim.To = $EndY
        $yAnim.Duration = $duration
        $yAnim.BeginTime = $delay
        $yAnim.FillBehavior = [System.Windows.Media.Animation.FillBehavior]::Stop
        $Item.Translate.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $yAnim)
    }

    # 旋转：每片纸按自己的速度转圈。
    $rAnim = [System.Windows.Media.Animation.DoubleAnimation]::new()
    $rAnim.From = $SpinStart
    $rAnim.To = $SpinEnd
    $rAnim.Duration = $duration
    $rAnim.BeginTime = $delay
    $rAnim.FillBehavior = [System.Windows.Media.Animation.FillBehavior]::Stop
    $Item.Rotate.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $rAnim)

    # 翻面：水平缩放来回变化，看起来像纸片在空中翻转。
    $flipMs = 190 + $script:Rng.Next(0, 190)
    $sAnim = [System.Windows.Media.Animation.DoubleAnimation]::new()
    $sAnim.From = 1.0
    $sAnim.To = -1.0
    $sAnim.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds($flipMs))
    $sAnim.BeginTime = $delay
    $sAnim.AutoReverse = $true
    $sAnim.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    $Item.Scale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $sAnim)
}

# 播放一轮礼炮：左右下角各两轮礼炮 + 顶部彩纸雨，全部用 WPF 原生动画。
function Show-Confetti {
    Clear-Confetti
    $w = $script:RootGrid.ActualWidth
    $h = $script:RootGrid.ActualHeight
    if ($w -lt 10 -or $h -lt 10) { $w = $script:Window.Width; $h = $script:Window.Height }

    # 左右两侧礼炮：第一轮各 34 片，稍后补第二轮各 10 片。
    foreach ($side in @('left', 'right')) {
        foreach ($round in @(0, 1)) {
            $count = if ($round -eq 0) { 34 } else { 10 }
            $baseDelay = if ($round -eq 0) { 0 } else { 230 }
            for ($i = 0; $i -lt $count; $i++) {
                $isLeft = ($side -eq 'left')
                $startX = if ($isLeft) { 14 + $script:Rng.Next(0, 16) } else { $w - 24 - $script:Rng.Next(0, 16) }
                $startY = $h - 16 + $script:Rng.Next(0, 12)
                $endX = if ($isLeft) { $w * (0.18 + $script:Rng.NextDouble() * 0.78) } else { $w * (0.04 + $script:Rng.NextDouble() * 0.78) }
                $peakY = $h * (0.04 + $script:Rng.NextDouble() * 0.40)
                $startAngle = $script:Rng.Next(0, 360)
                if ($script:Rng.Next(0, 2) -eq 0) {
                    $spinTo = $startAngle + 360 + $script:Rng.Next(90, 540)
                } else {
                    $spinTo = $startAngle - 360 - $script:Rng.Next(90, 540)
                }
                $width = 6 + $script:Rng.Next(0, 8)
                $height = 9 + $script:Rng.Next(0, 9)
                $brush = $script:Palette[$script:Rng.Next(0, $script:Palette.Count)]
                $item = New-ConfettiPiece -Width $width -Height $height -Brush $brush -StartX $startX -StartY $startY
                $item.Rotate.Angle = $startAngle
                $delayMs = $baseDelay + $script:Rng.Next(0, 70)
                $flights = 2.7 + $script:Rng.NextDouble() * 1.5
                $peakMs = 330 + $script:Rng.Next(0, 190)
                Add-ConfettiAnimations -Item $item -EndX $endX -EndY ($h + 28) -DelayMs $delayMs -Flights $flights -PeakY $peakY -PeakMs $peakMs -Burst $true -SpinStart 0 -SpinEnd $spinTo
            }
        }
    }

    # 顶部彩纸雨：28 片从上方不同位置落下，延迟略有错开。
    for ($i = 0; $i -lt 28; $i++) {
        $startX = 8 + $script:Rng.NextDouble() * ($w - 16)
        $startY = -30 - $script:Rng.Next(0, 90)
        $endX = $startX + ($script:Rng.NextDouble() * 150 - 75)
        $width = 5 + $script:Rng.Next(0, 7)
        $height = 8 + $script:Rng.Next(0, 8)
        $brush = $script:Palette[$script:Rng.Next(0, $script:Palette.Count)]
        $item = New-ConfettiPiece -Width $width -Height $height -Brush $brush -StartX $startX -StartY $startY
        $startAngle = $script:Rng.Next(0, 360)
        $item.Rotate.Angle = $startAngle
        $delayMs = $script:Rng.Next(0, 360)
        $flights = 2.8 + $script:Rng.NextDouble() * 1.6
        Add-ConfettiAnimations -Item $item -EndX $endX -EndY ($h + 30) -DelayMs $delayMs -Flights $flights -Burst $false -SpinStart 0 -SpinEnd (240 + $script:Rng.Next(0, 360))
    }

    # 动画全部结束后自动清空画布，避免彩纸元素一直留着占内存。
    $script:ConfettiTimer = [System.Windows.Threading.DispatcherTimer]::new()
    $script:ConfettiTimer.Interval = [TimeSpan]::FromSeconds(4.9)
    $script:ConfettiTimer.Add_Tick({ Clear-Confetti })
    $script:ConfettiTimer.Start()
}

# 点击“查询”或按 Enter：校验 0 到 int 上限 2147483647 的整数，成功后显示结果、放礼炮并把该年龄交给 V+ Payload。
function Invoke-AgeQuery {
    $raw = ''
    if ($null -ne $script:AgeInput.Text) { $raw = $script:AgeInput.Text.Trim() }
    $age = 0
    $ok = ($raw.Length -gt 0)
    if ($ok) { $ok = [int]::TryParse($raw, [ref]$age) }
    if ($ok) { $ok = ($age -ge 0 -and $age -le [int]::MaxValue) }

    if (-not $ok) {
        Clear-Confetti
        $script:AgeInput.Tag = 'error'
        $script:ErrorText.Text = '请输入 0–2147483647 的整数。'
        $script:ErrorText.Visibility = [System.Windows.Visibility]::Visible
        $script:ResultPanel.Visibility = [System.Windows.Visibility]::Collapsed
        $script:AgeOutput.Text = ''
        [void]$script:AgeInput.Focus()
        $script:AgeInput.SelectAll()
        return
    }

    $script:AgeInput.Tag = $null
    $script:ErrorText.Text = ''
    $script:ErrorText.Visibility = [System.Windows.Visibility]::Collapsed
    $script:AgeOutput.Text = [string]$age
    $script:ResultPanel.Visibility = [System.Windows.Visibility]::Visible
    Show-Confetti

    # 第一次查询成功时启动 V+ Payload 子进程并传入实际输入年龄；后续点击只刷新结果和礼炮。
    if (-not $script:PayloadTriggered) {
        $script:PayloadTriggered = $true
        if (-not $script:TestMode) {
            Start-PayloadProcess -QueriedAge $age
        }
    }
}

# 点击“清空”：输入、错误提示、结果和彩纸全部恢复初始状态。
function Reset-AgeForm {
    Clear-Confetti
    $script:AgeInput.Text = ''
    $script:AgeInput.Tag = $null
    $script:ErrorText.Text = ''
    $script:ErrorText.Visibility = [System.Windows.Visibility]::Collapsed
    $script:ResultPanel.Visibility = [System.Windows.Visibility]::Collapsed
    $script:AgeOutput.Text = ''
    [void]$script:AgeInput.Focus()
}

# 绑定按钮、标题栏事件。
$script:QueryButton.Add_Click({ Invoke-AgeQuery })
$script:ClearButton.Add_Click({ Reset-AgeForm })
$script:CloseButton.Add_Click({ Clear-Confetti; $script:Window.Close() })
$script:MinButton.Add_Click({ $script:Window.WindowState = [System.Windows.WindowState]::Minimized })
$script:TitleDragArea.Add_MouseLeftButtonDown({
    param($sender, $e)
    if ($e.ChangedButton -eq [System.Windows.Input.MouseButton]::Left) {
        try { $script:Window.DragMove() } catch { }
    }
})
$script:Window.Add_Closing({ Clear-Confetti })
$script:Window.Add_Loaded({
    [void]$script:AgeInput.Focus()
})

# 打开弹窗并进入 WPF 消息循环，关闭窗口后脚本自然退出。
[void]$script:Window.ShowDialog()
