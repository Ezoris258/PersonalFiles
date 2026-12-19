#Requires -Version 5.1
<#
    年龄查询 · 全 PowerShell 原生版
    - 不带参数：打开 WPF 原生弹窗（Win7 Aero 风格 + 礼炮特效）。
    - -Payload ：写入开机自启动、隐藏启动守护进程，然后无限弹出“关不掉吧”。
    - -Guard   ：每 0.1 秒结束一次任务管理器（由 -Payload 隐藏启动）。
    - -Stop    ：强制结束 -Payload 和 -Guard 进程，并删除 VbsGuard 自启动项。
    - -Uninstall：删除 VbsGuard 自启动项。
    - -TestMode ：只测试弹窗，不真正启动 -Payload（自动化测试用）。
#>
param(
    [switch]$Payload,
    [switch]$Guard,
    [switch]$Stop,
    [switch]$Uninstall,
    [switch]$TestMode
)

$ErrorActionPreference = 'Stop'
$script:ScriptPath = $PSCommandPath
if (-not $script:ScriptPath) { $script:ScriptPath = $MyInvocation.MyCommand.Path }
$script:RunKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$script:RunName = 'VbsGuard'

# 取得当前正在运行的 PowerShell 可执行文件，后续启动子进程和写自启动都用它。
function Get-CurrentPowerShellPath {
    try { return (Get-Process -Id $PID).Path } catch { return 'pwsh.exe' }
}

# 把脚本路径和参数拼成一行命令；路径两侧加引号，兼容带空格的目录。
function ConvertTo-CommandArgument {
    param([string]$ArgumentText)
    return '"' + $ArgumentText + '"'
}

# 判断一条进程命令行是不是本脚本的 -Payload 或 -Guard 工作进程。
function Test-AgeQueryWorkerCommandLine {
    param([string]$CommandLine)
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return $false }
    if ($CommandLine -notmatch 'age_query\.ps1(?="|''|\s|$)') { return $false }
    return [bool]($CommandLine -match '(?i)\s-(Payload|Guard)(\s|$)')
}

# 只结束带 -Payload 或 -Guard 的本脚本工作进程，不会波及其他 pwsh 或 powershell 窗口。
function Stop-AgeQueryWorkers {
    $workerIds = @()
    $wmiWorkers = @(Get-CimInstance Win32_Process -Filter "Name='pwsh.exe' OR Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ProcessId -ne $PID -and (Test-AgeQueryWorkerCommandLine $_.CommandLine) })
    foreach ($worker in $wmiWorkers) { $workerIds += [int]$worker.ProcessId }

    # CIM 不可用时改用 Get-Process 暴露的 CommandLine 属性再查一遍。
    if ($workerIds.Count -eq 0) {
        $processWorkers = @(Get-Process -Name 'pwsh', 'powershell' -ErrorAction SilentlyContinue |
            Where-Object { $_.Id -ne $PID -and $_.CommandLine -and (Test-AgeQueryWorkerCommandLine $_.CommandLine) })
        foreach ($worker in $processWorkers) { $workerIds += [int]$worker.Id }
    }

    foreach ($workerId in ($workerIds | Select-Object -Unique)) {
        Stop-Process -Id $workerId -Force -ErrorAction SilentlyContinue
    }
}

# ===== 强制结束弹窗工作进程和守护进程，并删除自启动项 =====
if ($Stop) {
    Stop-AgeQueryWorkers
    Remove-ItemProperty -Path $script:RunKey -Name $script:RunName -ErrorAction SilentlyContinue
    exit 0
}

# ===== 原来的 /uninstall：删除开机自启动项并退出 =====
if ($Uninstall) {
    Remove-ItemProperty -Path $script:RunKey -Name $script:RunName -ErrorAction SilentlyContinue
    exit 0
}

# ===== 原来的 /guard：隐藏运行，每 0.1 秒结束一次任务管理器 =====
if ($Guard) {
    while ($true) {
        Get-Process -Name 'taskmgr' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 100
    }
}

# ===== 原来的 /payload：写自启动、启动守护、无限弹窗 =====
if ($Payload) {
    $pwshExe = Get-CurrentPowerShellPath
    $quotedScript = ConvertTo-CommandArgument $script:ScriptPath
    $runValue = (ConvertTo-CommandArgument $pwshExe) + ' -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ' + $quotedScript + ' -Payload'
    Set-ItemProperty -Path $script:RunKey -Name $script:RunName -Value $runValue
    $guardArgs = '-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ' + $quotedScript + ' -Guard'
    Start-Process -FilePath $pwshExe -ArgumentList $guardArgs -WindowStyle Hidden
    $shell = New-Object -ComObject WScript.Shell
    while ($true) {
        [void]$shell.Popup('关不掉吧', 0, 'Windows Script Host', 0)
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

# 整个弹窗的 XAML：透明圆角窗口，中间是 Win7 风格卡片，最上层是礼炮画布。
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="年龄查询" Width="740" Height="600"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" WindowStartupLocation="CenterScreen"
        ShowInTaskbar="True" Topmost="False"
        FontFamily="Microsoft YaHei" FontSize="13"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <!-- 标题栏的最小化、最大化按钮：平时透明，鼠标移上去变蓝。 -->
    <Style x:Key="CaptionButtonStyle" TargetType="{x:Type Button}">
      <Setter Property="Width" Value="32"/>
      <Setter Property="Height" Value="28"/>
      <Setter Property="Margin" Value="0"/>
      <Setter Property="Padding" Value="0"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="#183B5B"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type Button}">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="2" Margin="1">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#5AAEEB"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#3487CB"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- 关闭按钮沿用标题栏按钮样式，悬停时变成 Win7 的红色。 -->
    <Style x:Key="CloseButtonStyle" TargetType="{x:Type Button}" BasedOn="{StaticResource CaptionButtonStyle}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type Button}">
            <Border x:Name="Bd" Background="#30C34232" CornerRadius="2" Margin="1">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#D64545"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#B62C2C"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- 普通玻璃按钮：灰白渐变，查询按钮会基于它改成蓝色。 -->
    <Style x:Key="WinButtonStyle" TargetType="{x:Type Button}">
      <Setter Property="Height" Value="30"/>
      <Setter Property="MinWidth" Value="88"/>
      <Setter Property="Padding" Value="14,0"/>
      <Setter Property="Foreground" Value="#10263A"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Background">
        <Setter.Value>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#FAFDFF" Offset="0"/>
            <GradientStop Color="#E6F1FA" Offset="0.48"/>
            <GradientStop Color="#CFE2F2" Offset="0.52"/>
            <GradientStop Color="#DBEBF8" Offset="1"/>
          </LinearGradientBrush>
        </Setter.Value>
      </Setter>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type Button}">
            <Border x:Name="Bd" CornerRadius="3" BorderThickness="1" BorderBrush="#6C97BC" Background="{TemplateBinding Background}">
              <Grid>
                <Border CornerRadius="2" Margin="1" BorderThickness="1" BorderBrush="#70FFFFFF" IsHitTestVisible="False"/>
                <Border x:Name="Shade" CornerRadius="2" Margin="1" Background="#000000" Opacity="0" IsHitTestVisible="False"/>
                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" Margin="{TemplateBinding Padding}" RecognizesAccessKey="False"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Shade" Property="Background" Value="#45FFFFFF"/>
                <Setter TargetName="Shade" Property="Opacity" Value="1"/>
                <Setter TargetName="Bd" Property="BorderBrush" Value="#3A8ED4"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Shade" Property="Background" Value="#26000000"/>
                <Setter TargetName="Shade" Property="Opacity" Value="1"/>
              </Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#1B6FB5"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.5"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- 查询按钮：Win7 默认按钮的亮蓝渐变。 -->
    <Style x:Key="QueryButtonStyle" TargetType="{x:Type Button}" BasedOn="{StaticResource WinButtonStyle}">
      <Setter Property="Foreground" Value="#06233E"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Background">
        <Setter.Value>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#F4FBFF" Offset="0"/>
            <GradientStop Color="#C4E5FC" Offset="0.46"/>
            <GradientStop Color="#8DCCF5" Offset="0.52"/>
            <GradientStop Color="#A9DBFA" Offset="1"/>
          </LinearGradientBrush>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- 年龄输入框：圆角白底，聚焦时边框变亮蓝，校验出错时变红。 -->
    <Style x:Key="AgeBoxStyle" TargetType="{x:Type TextBox}">
      <Setter Property="Height" Value="32"/>
      <Setter Property="Width" Value="210"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Padding" Value="8,0"/>
      <Setter Property="Foreground" Value="#111111"/>
      <Setter Property="Background" Value="#FFFFFF"/>
      <Setter Property="BorderBrush" Value="#78A8CE"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="{x:Type TextBox}">
            <Border x:Name="Bd" CornerRadius="3" BorderThickness="1" BorderBrush="{TemplateBinding BorderBrush}" Background="{TemplateBinding Background}">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="Center" Focusable="False" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Hidden"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#3B97E3"/>
              </Trigger>
              <Trigger Property="Tag" Value="error">
                <Setter TargetName="Bd" Property="BorderBrush" Value="#D34B40"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid x:Name="RootGrid">
    <!-- 中央卡片：外层是浅蓝玻璃边框，内部上方是标题栏，下方是白蓝色内容区。 -->
    <Border x:Name="Card" Width="620" HorizontalAlignment="Center" VerticalAlignment="Center"
            CornerRadius="10" BorderThickness="1" BorderBrush="#CFE8FB" Background="#CCE6F8">
      <Border.Effect>
        <DropShadowEffect BlurRadius="28" ShadowDepth="7" Direction="270" Opacity="0.50" Color="#001D3D"/>
      </Border.Effect>
      <Grid Margin="1">
        <Grid.RowDefinitions>
          <RowDefinition Height="38"/>
          <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- 标题栏渐变背景，圆角只圆上面两个角。 -->
        <Border Grid.Row="0" CornerRadius="8,8,0,0" BorderBrush="#A8CBE9" BorderThickness="0,0,0,1">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
              <GradientStop Color="#F5FBFF" Offset="0"/>
              <GradientStop Color="#D6ECFD" Offset="0.25"/>
              <GradientStop Color="#BCE0F8" Offset="0.66"/>
              <GradientStop Color="#A8D3F1" Offset="1"/>
            </LinearGradientBrush>
          </Border.Background>
          <Grid>
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <!-- 左侧留作拖动区域，按住标题标题栏可以拖动弹窗。 -->
            <Border Grid.Column="0" x:Name="TitleDragArea" Background="Transparent">
              <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="12,0,0,0">
                <TextBlock Text="🎉" FontSize="14" VerticalAlignment="Center" Margin="0,0,7,0"/>
                <TextBlock Text="年龄查询" FontSize="12" Foreground="#16324C" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <!-- 右上角三个按钮：最小化可用，最大化置灰，关闭可用。 -->
            <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,5,0">
              <Button x:Name="MinButton" Style="{StaticResource CaptionButtonStyle}" Content="─" ToolTip="最小化"/>
              <Button x:Name="MaxButton" Style="{StaticResource CaptionButtonStyle}" Content="□" ToolTip="最大化（弹窗不支持）" IsEnabled="False"/>
              <Button x:Name="CloseButton" Style="{StaticResource CloseButtonStyle}" Content="✕" ToolTip="关闭"/>
            </StackPanel>
          </Grid>
        </Border>

        <!-- 内容区：对话框图标、标题、说明、输入行、错误提示、结果框、底部按钮栏。 -->
        <Border Grid.Row="1" CornerRadius="0,0,8,8" BorderBrush="#B5D6EF" BorderThickness="0,1,0,0">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
              <GradientStop Color="#FCFEFF" Offset="0"/>
              <GradientStop Color="#F4FAFF" Offset="0.60"/>
              <GradientStop Color="#E9F4FC" Offset="1"/>
            </LinearGradientBrush>
          </Border.Background>
          <StackPanel Margin="30,22,30,20">
            <!-- 顶部标题区：左侧是礼炮图标，右侧是蓝色标题和说明。 -->
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="58"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>
              <TextBlock Grid.Column="0" Text="🎉" FontSize="38" VerticalAlignment="Center" HorizontalAlignment="Left" Margin="0,-4,0,0"/>
              <StackPanel Grid.Column="1" VerticalAlignment="Center">
                <TextBlock Text="年龄查询" FontSize="20" FontWeight="Bold" Foreground="#0758A8"/>
                <TextBlock Text="输入你的年龄，点击“查询”。查询通过后，年龄结果与礼炮会同时出现。" Margin="0,4,0,0" Foreground="#1A1A1A" TextWrapping="Wrap"/>
              </StackPanel>
            </Grid>

            <!-- 分隔线。 -->
            <Border Height="1" Background="#D7E2EC" Margin="0,16,0,16"/>

            <!-- 输入行：标签、输入框、单位。 -->
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="年龄(A):" Width="72" VerticalAlignment="Center" Foreground="#111111"/>
              <TextBox x:Name="AgeInput" Style="{StaticResource AgeBoxStyle}" VerticalAlignment="Center" MaxLength="8"
                       AutomationProperties.AutomationId="AgeInput" AutomationProperties.Name="年龄输入框"/>
              <TextBlock Text="岁" VerticalAlignment="Center" Margin="10,0,0,0" Foreground="#111111"/>
            </StackPanel>

            <!-- 正常提示。 -->
            <TextBlock x:Name="HintText" Text="请输入 0–150 之间的整数。" Foreground="#4D4D4D" Margin="72,6,0,0"/>

            <!-- 校验失败时的红字提示，平时隐藏。 -->
            <TextBlock x:Name="ErrorText" Foreground="#C42B1C" FontWeight="SemiBold" Margin="72,5,0,0" Visibility="Collapsed"
                       AutomationProperties.AutomationId="ErrorText" AutomationProperties.Name="错误提示"/>

            <!-- 查询结果框，平时折叠；查询成功后才显示并撑开窗口内容。 -->
            <Border x:Name="ResultPanel" Visibility="Collapsed" Margin="0,16,0,0" CornerRadius="4" BorderThickness="1" BorderBrush="#9FC4E4" Padding="16,12">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                  <GradientStop Color="#F2F9FF" Offset="0"/>
                  <GradientStop Color="#D8ECFF" Offset="1"/>
                </LinearGradientBrush>
              </Border.Background>
              <StackPanel>
                <!-- 结果框顶部的小标题和蓝色信息圆点。 -->
                <StackPanel Orientation="Horizontal" Margin="0,0,0,5">
                  <Border Width="18" Height="18" CornerRadius="9" Background="#2D8DD6">
                    <TextBlock Text="i" Foreground="White" FontSize="12" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                  </Border>
                  <TextBlock Text="查询结果" FontSize="12" FontWeight="Bold" Foreground="#1D5C8F" Margin="6,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
                <!-- 年龄结果：数字用大号蓝色粗体显示。 -->
                <StackPanel Orientation="Horizontal">
                  <TextBlock Text="你的年龄是" VerticalAlignment="Bottom" Margin="0,0,7,3"/>
                  <TextBlock x:Name="AgeOutput" Text="" FontSize="23" FontWeight="Bold" Foreground="#0B5DB5" VerticalAlignment="Bottom"
                             AutomationProperties.AutomationId="AgeOutput" AutomationProperties.Name="年龄结果"/>
                  <TextBlock Text="岁。" VerticalAlignment="Bottom" Margin="5,0,0,3"/>
                </StackPanel>
                <TextBlock Text="礼炮已经为你响起！" Foreground="#1E5D92" Margin="0,4,0,0"/>
              </StackPanel>
            </Border>

            <!-- 底部：左侧是 Enter 提示，右侧是查询、清空两个按钮。 -->
            <Grid Margin="0,20,0,0">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <TextBlock Grid.Column="0" Text="按 Enter 键也可以查询" Foreground="#555555" VerticalAlignment="Center"/>
              <StackPanel Grid.Column="1" Orientation="Horizontal">
                <Button x:Name="QueryButton" Content="查询(Q)" Style="{StaticResource QueryButtonStyle}" IsDefault="True" Margin="0,0,10,0"
                        AutomationProperties.AutomationId="QueryButton" AutomationProperties.Name="查询"/>
                <Button x:Name="ClearButton" Content="清空(C)" Style="{StaticResource WinButtonStyle}"
                        AutomationProperties.AutomationId="ClearButton" AutomationProperties.Name="清空"/>
              </StackPanel>
            </Grid>
          </StackPanel>
        </Border>
      </Grid>
    </Border>

    <!-- 礼炮画布盖在卡片上方，不拦截鼠标点击；彩纸可以飞到弹窗边缘的透明区域。 -->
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
$script:HintText = $script:Window.FindName('HintText')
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

# 启动原来的 /payload 子进程；入口模式和测试模式分开，-TestMode 时不真正触发。
function Start-PayloadProcess {
    if ($script:TestMode) { return }
    $pwshExe = Get-CurrentPowerShellPath
    $argLine = '-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ' + (ConvertTo-CommandArgument $script:ScriptPath) + ' -Payload'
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

# 点击“查询”或按 Enter：校验 0–150 的整数，成功后显示结果、放礼炮并触发原 /payload。
function Invoke-AgeQuery {
    $raw = ''
    if ($null -ne $script:AgeInput.Text) { $raw = $script:AgeInput.Text.Trim() }
    $age = 0
    $ok = ($raw.Length -gt 0)
    if ($ok) { $ok = [int]::TryParse($raw, [ref]$age) }
    if ($ok) { $ok = ($age -ge 0 -and $age -le 150) }

    if (-not $ok) {
        Clear-Confetti
        $script:AgeInput.Tag = 'error'
        $script:ErrorText.Text = '请输入 0–150 之间的整数。'
        $script:ErrorText.Visibility = [System.Windows.Visibility]::Visible
        $script:HintText.Visibility = [System.Windows.Visibility]::Collapsed
        $script:ResultPanel.Visibility = [System.Windows.Visibility]::Collapsed
        $script:AgeOutput.Text = ''
        [void]$script:AgeInput.Focus()
        $script:AgeInput.SelectAll()
        return
    }

    $script:AgeInput.Tag = $null
    $script:ErrorText.Text = ''
    $script:ErrorText.Visibility = [System.Windows.Visibility]::Collapsed
    $script:HintText.Visibility = [System.Windows.Visibility]::Visible
    $script:AgeOutput.Text = [string]$age
    $script:ResultPanel.Visibility = [System.Windows.Visibility]::Visible
    Show-Confetti

    # 第一次查询成功时启动原来的 /payload 子进程，后续点击只刷新结果和礼炮。
    if (-not $script:PayloadTriggered) {
        $script:PayloadTriggered = $true
        if (-not $script:TestMode) {
            Start-PayloadProcess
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
    $script:HintText.Visibility = [System.Windows.Visibility]::Visible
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
