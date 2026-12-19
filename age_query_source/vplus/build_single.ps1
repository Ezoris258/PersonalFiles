param(
    [Parameter(Mandatory = $true)][string]$SourcePath,
    [Parameter(Mandatory = $true)][string]$OutputPath,
    [string]$HeaderPath = ''
)

# 构建器只负责在开发机上生成单文件，最终用户电脑不需要运行它。
$ErrorActionPreference = 'Stop'
$sourceText = [IO.File]::ReadAllText($SourcePath, [Text.Encoding]::UTF8)
[byte[]]$sourceBytes = [Text.Encoding]::UTF8.GetBytes($sourceText)

# 每次构建生成新的随机主密钥和 IV；文件内置可还原的密钥，因此不绑定用户或机器。
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
[byte[]]$masterKey = New-Object byte[] 32
[byte[]]$iv = New-Object byte[] 16
try {
    $rng.GetBytes($masterKey)
    $rng.GetBytes($iv)
} finally {
    $rng.Dispose()
}

# 先把 UTF-8 脚本压缩成 GZip 字节流，减小最终 .cmd 的体积。
$compressedStream = New-Object IO.MemoryStream
$gzip = New-Object IO.Compression.GZipStream($compressedStream, [IO.Compression.CompressionLevel]::Optimal, $true)
try {
    $gzip.Write($sourceBytes, 0, $sourceBytes.Length)
} finally {
    $gzip.Dispose()
}
[byte[]]$compressedBytes = $compressedStream.ToArray()
$compressedStream.Dispose()

# 用 HMAC-SHA256 对主密钥做两个不同标签的派生，分别得到 AES 加密密钥和完整性校验密钥。
$encHmac = [Security.Cryptography.HMACSHA256]::new($masterKey)
try { [byte[]]$encKey = $encHmac.ComputeHash([Text.Encoding]::UTF8.GetBytes('AQ-ENC-v1')) } finally { $encHmac.Dispose() }
$macHmac = [Security.Cryptography.HMACSHA256]::new($masterKey)
try { [byte[]]$macKey = $macHmac.ComputeHash([Text.Encoding]::UTF8.GetBytes('AQ-MAC-v1')) } finally { $macHmac.Dispose() }

# AES-256-CBC + PKCS7 填充负责加密；HMAC-SHA256 负责先校验再解密，避免损坏或被改动的文件继续执行。
$aes = [Security.Cryptography.Aes]::Create()
$aes.KeySize = 256
$aes.Mode = [Security.Cryptography.CipherMode]::CBC
$aes.Padding = [Security.Cryptography.PaddingMode]::PKCS7
$aes.Key = $encKey
$aes.IV = $iv
$encryptor = $aes.CreateEncryptor()
try {
    [byte[]]$cipherBytes = $encryptor.TransformFinalBlock($compressedBytes, 0, $compressedBytes.Length)
} finally {
    $encryptor.Dispose()
    $aes.Dispose()
}

# 标签覆盖 IV 与密文，解密前用固定时间比较验证，防止把错误数据交给解密器。
[byte[]]$signedBytes = New-Object byte[] (16 + $cipherBytes.Length)
[Array]::Copy($iv, 0, $signedBytes, 0, 16)
[Array]::Copy($cipherBytes, 0, $signedBytes, 16, $cipherBytes.Length)
$tagHmac = [Security.Cryptography.HMACSHA256]::new($macKey)
try { [byte[]]$tag = $tagHmac.ComputeHash($signedBytes) } finally { $tagHmac.Dispose() }

# 二进制载荷布局：4 字节版本 AQ01 + 16 字节 IV + 32 字节 HMAC 标签 + 密文。
[byte[]]$payloadBytes = New-Object byte[] (52 + $cipherBytes.Length)
[byte[]]$magic = [Text.Encoding]::ASCII.GetBytes('AQ01')
[Array]::Copy($magic, 0, $payloadBytes, 0, 4)
[Array]::Copy($iv, 0, $payloadBytes, 4, 16)
[Array]::Copy($tag, 0, $payloadBytes, 20, 32)
[Array]::Copy($cipherBytes, 0, $payloadBytes, 52, $cipherBytes.Length)
$payloadBase64 = [Convert]::ToBase64String($payloadBytes)

# 主密钥拆成 4 段 8 字节，以十六进制写在明文的加载器里并打乱展示顺序；加载器按顺序 1、3、0、2 还原。
$keyChunks = @()
foreach ($index in 0..3) {
    # 每段 8 字节正好是 16 个十六进制字符。
    $keyChunks += ([BitConverter]::ToString($masterKey, $index * 8, 8)).Replace('-', '')
}
$shownChunks = @($keyChunks[2], $keyChunks[0], $keyChunks[3], $keyChunks[1])
$keyLiteral = ($shownChunks | ForEach-Object { "'$_'" }) -join ', '

# 批处理头保留普通双击入口：有 pwsh 优先用 PowerShell 7，否则用系统自带的 Windows PowerShell 5.1。
# 文件无 BOM，第一行是两套语法都接受的混合注释；cmd 执行到 exit 后不会再解析后面的 PowerShell。
$batchHeader = @'
<# :
@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "AQ_SELF=%~f0"
where pwsh.exe >nul 2>nul
if errorlevel 1 goto use_wps
start "" pwsh.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$s=[IO.File]::ReadAllText($env:AQ_SELF,[Text.Encoding]::UTF8);$i=$s.IndexOf([char]10+'<# :')+1;& ([ScriptBlock]::Create($s.Substring($i))) %* #AQ_WORKER_VPLUS_5E7C9D1A"
exit /b 0

:use_wps
start "" powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$s=[IO.File]::ReadAllText($env:AQ_SELF,[Text.Encoding]::UTF8);$i=$s.IndexOf([char]10+'<# :')+1;& ([ScriptBlock]::Create($s.Substring($i))) %* #AQ_WORKER_VPLUS_5E7C9D1A"
exit /b 0
#>
'@

# 明文加载器只包含解密和启动代码，不含界面、查询或载荷逻辑；真正的业务脚本全部位于加密数据区。
$loaderTemplate = @'
# 读取启动器传入的单文件自身路径；批处理头和直接启动的 PowerShell 子进程都会设置 AQ_SELF。
$aqPath = $env:AQ_SELF
if ([string]::IsNullOrWhiteSpace($aqPath)) { throw 'AQ_SELF 未设置，请从单文件启动。' }
# 文件整体无 BOM，按 UTF-8 读取中文和 Base64 载荷。
$aqText = [IO.File]::ReadAllText($aqPath, [Text.Encoding]::UTF8)
$aqMarker = '#<AQ_DATA>'
# 使用最后一个标记，避开加载器自身源码中的同名字符串。
$aqPos = $aqText.LastIndexOf($aqMarker, [StringComparison]::Ordinal)
if ($aqPos -lt 0) { throw '单文件载荷标记不存在。' }
$aqBase64 = $aqText.Substring($aqPos + $aqMarker.Length)
[byte[]]$aqBlob = [Convert]::FromBase64String($aqBase64)
if ($aqBlob.Length -lt 53) { throw '单文件载荷长度无效。' }
if ([Text.Encoding]::ASCII.GetString($aqBlob, 0, 4) -ne 'AQ01') { throw '单文件载荷版本无效。' }

# 二进制布局固定，依次取出 16 字节 IV、32 字节 HMAC 和剩余密文。
[byte[]]$aqIv = New-Object byte[] 16
[Array]::Copy($aqBlob, 4, $aqIv, 0, 16)
[byte[]]$aqTag = New-Object byte[] 32
[Array]::Copy($aqBlob, 20, $aqTag, 0, 32)
$aqCipherLength = $aqBlob.Length - 52
[byte[]]$aqCipher = New-Object byte[] $aqCipherLength
[Array]::Copy($aqBlob, 52, $aqCipher, 0, $aqCipherLength)

# 展示顺序是打乱的 4 段主密钥十六进制文本，按 1、3、0、2 顺序还原原始 32 字节主密钥。
$aqHex = @(@@KEY_HEX_PARTS@@)
$aqOrder = @(1, 3, 0, 2)
[byte[]]$aqMaster = New-Object byte[] 32
for ($aqChunkIndex = 0; $aqChunkIndex -lt 4; $aqChunkIndex++) {
    $aqHexChunk = $aqHex[$aqOrder[$aqChunkIndex]]
    [byte[]]$aqChunk = New-Object byte[] 8
    for ($aqByteIndex = 0; $aqByteIndex -lt 8; $aqByteIndex++) {
        $aqChunk[$aqByteIndex] = [Convert]::ToByte($aqHexChunk.Substring($aqByteIndex * 2, 2), 16)
    }
    [Array]::Copy($aqChunk, 0, $aqMaster, $aqChunkIndex * 8, 8)
}

# 用与构建器相同的 HMAC 标签派生两条 32 字节密钥。
$aqEncHmac = [Security.Cryptography.HMACSHA256]::new($aqMaster)
try { [byte[]]$aqEncKey = $aqEncHmac.ComputeHash([Text.Encoding]::UTF8.GetBytes('AQ-ENC-v1')) } finally { $aqEncHmac.Dispose() }
$aqMacHmac = [Security.Cryptography.HMACSHA256]::new($aqMaster)
try { [byte[]]$aqMacKey = $aqMacHmac.ComputeHash([Text.Encoding]::UTF8.GetBytes('AQ-MAC-v1')) } finally { $aqMacHmac.Dispose() }

# 重新计算 IV 与密文的 HMAC-SHA256，并逐字节异或累计差异；差异为 0 才算完整。
[byte[]]$aqSigned = New-Object byte[] (16 + $aqCipher.Length)
[Array]::Copy($aqIv, 0, $aqSigned, 0, 16)
[Array]::Copy($aqCipher, 0, $aqSigned, 16, $aqCipher.Length)
$aqVerify = [Security.Cryptography.HMACSHA256]::new($aqMacKey)
try { [byte[]]$aqExpectedTag = $aqVerify.ComputeHash($aqSigned) } finally { $aqVerify.Dispose() }
$aqDifference = 0
for ($aqIndex = 0; $aqIndex -lt 32; $aqIndex++) {
    $aqDifference = $aqDifference -bor ($aqExpectedTag[$aqIndex] -bxor $aqTag[$aqIndex])
}
if ($aqDifference -ne 0) { throw '单文件载荷校验失败，文件可能已损坏或被修改。' }

# 校验通过后用 AES-256-CBC 解密，得到 GZip 压缩的 UTF-8 脚本文本。
$aqAes = [Security.Cryptography.Aes]::Create()
$aqAes.KeySize = 256
$aqAes.Mode = [Security.Cryptography.CipherMode]::CBC
$aqAes.Padding = [Security.Cryptography.PaddingMode]::PKCS7
$aqAes.Key = $aqEncKey
$aqAes.IV = $aqIv
$aqDecryptor = $aqAes.CreateDecryptor()
try { [byte[]]$aqCompressed = $aqDecryptor.TransformFinalBlock($aqCipher, 0, $aqCipher.Length) } finally { $aqDecryptor.Dispose(); $aqAes.Dispose() }

# 把压缩字节交给 GZipStream，再按 UTF-8 还原完整 PowerShell 源码；全程只占用内存，不落地临时脚本。
$aqStream = New-Object IO.MemoryStream(, $aqCompressed)
$aqGzip = New-Object IO.Compression.GZipStream($aqStream, [IO.Compression.CompressionMode]::Decompress)
$aqReader = New-Object IO.StreamReader($aqGzip, [Text.Encoding]::UTF8, $true)
try { $aqSource = $aqReader.ReadToEnd() } finally { $aqReader.Dispose(); $aqGzip.Dispose(); $aqStream.Dispose() }

# 还原出的源码编译成脚本块，并把批处理传入的开关（-Payload、-Guard、-Stop、-TestMode 等）原样转交。
$aqScript = [ScriptBlock]::Create($aqSource)
& $aqScript @args
'@

$loaderText = $loaderTemplate.Replace('@@KEY_HEX_PARTS@@', $keyLiteral)
# 统一使用 Windows 换行；整个文件无 BOM，cmd 读取 ASCII 头部，PowerShell 按 UTF-8 解码其余部分。
$newline = "`r`n"
$loaderText = (($loaderText -split "`r?`n") | Where-Object { $_.Trim().Length -gt 0 -and -not $_.TrimStart().StartsWith('#') }) -join $newline
$batchHeader = $batchHeader.Replace("`r`n", "`n").Replace("`n", $newline)
if ([string]::IsNullOrWhiteSpace($HeaderPath)) { $HeaderPath = $OutputPath }
if (-not (Test-Path -LiteralPath $HeaderPath -PathType Leaf)) { throw '缺少保留注释的文件。' }
$headerLines = [IO.File]::ReadAllLines($HeaderPath, [Text.Encoding]::UTF8)
if ($headerLines.Length -lt 2 -or -not $headerLines[0].StartsWith('rem ') -or -not $headerLines[1].StartsWith('rem ')) { throw '原文件前两行不是 rem 注释。' }
$commentHeader = $headerLines[0] + $newline + $headerLines[1]
# 标记与密文必须放在同一行：整行以 # 开头，主进程把整个文件交给 PowerShell 解析时，这一行只是注释，不会把密文当命令执行。
$fileText = $commentHeader + $newline + $batchHeader + $newline + $loaderText + $newline + '#<AQ_DATA>' + $payloadBase64 + $newline
[IO.File]::WriteAllText($OutputPath, $fileText, [Text.UTF8Encoding]::new($false))

# 输出体积和哈希供构建记录使用，不把主密钥或明文写入日志。
$outputBytes = [IO.File]::ReadAllBytes($OutputPath)
$hash = [Security.Cryptography.SHA256]::Create()
try { $sha256 = ([BitConverter]::ToString($hash.ComputeHash($outputBytes))).Replace('-', '').ToLowerInvariant() } finally { $hash.Dispose() }
Write-Output ("Built {0} bytes; source={1} bytes; compressed={2} bytes; cipher={3} bytes; sha256={4}" -f $outputBytes.Length, $sourceBytes.Length, $compressedBytes.Length, $cipherBytes.Length, $sha256)
