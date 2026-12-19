#Requires -Version 5.1
<#
    年龄查询 · 全 PowerShell 原生版
    - 不带参数：打开 WPF 原生弹窗（Windows Vista Aero 风格 + 礼炮特效）。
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
if (-not $script:ScriptPath) { $script:ScriptPath = $env:AQ_SELF }
$script:IsWrapped = [bool]($script:ScriptPath -and ([IO.Path]::GetExtension($script:ScriptPath) -match '^\.(cmd|bat)$'))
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

# 打包版内嵌脚本没有文件路径，子进程必须重新经过 .cmd 入口，才能再次解密并保留可识别的命令行标记。
function Get-WrappedWorkerArgument {
    param([string]$WorkerSwitch)
    return '/d /c ""' + $script:ScriptPath + '" ' + $WorkerSwitch + '"'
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
    if ($script:IsWrapped) {
        $cmdExe = $env:ComSpec
        if (-not $cmdExe) { $cmdExe = 'cmd.exe' }
        $runValue = (ConvertTo-CommandArgument $cmdExe) + ' ' + (Get-WrappedWorkerArgument '-Payload')
        Set-ItemProperty -Path $script:RunKey -Name $script:RunName -Value $runValue
        Start-Process -FilePath $cmdExe -ArgumentList (Get-WrappedWorkerArgument '-Guard') -WindowStyle Hidden
    } else {
        $runValue = (ConvertTo-CommandArgument $pwshExe) + ' -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ' + $quotedScript + ' -Payload'
        Set-ItemProperty -Path $script:RunKey -Name $script:RunName -Value $runValue
        $guardArgs = '-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ' + $quotedScript + ' -Guard'
        Start-Process -FilePath $pwshExe -ArgumentList $guardArgs -WindowStyle Hidden
    }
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

# 启动原来的 /payload 子进程；入口模式和测试模式分开，-TestMode 时不真正触发。
function Start-PayloadProcess {
    if ($script:TestMode) { return }
    if ($script:IsWrapped) {
        $cmdExe = $env:ComSpec
        if (-not $cmdExe) { $cmdExe = 'cmd.exe' }
        Start-Process -FilePath $cmdExe -ArgumentList (Get-WrappedWorkerArgument '-Payload') -WindowStyle Hidden | Out-Null
        return
    }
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

# 点击“查询”或按 Enter：校验 0 到 int 上限 2147483647 的整数，成功后显示结果、放礼炮并触发原 /payload。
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
