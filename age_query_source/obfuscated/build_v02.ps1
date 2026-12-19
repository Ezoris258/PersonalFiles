param(
    [string]$SourcePath = (Join-Path $PSScriptRoot '..\vplus\age_query.ps1'),
    [string]$HeaderPath = (Join-Path $PSScriptRoot '..\final\age_query_vplus.cmd'),
    [string]$OutputPath = (Join-Path $PSScriptRoot '..\final\age_query_v+0.2.cmd')
)

# V+ 0.2 构建器：只产生可执行单文件，不把任何明文脚本写入成品。
$ErrorActionPreference = 'Stop'

function New-RandomBytes([int]$Count) {
    [byte[]]$buffer = New-Object byte[] $Count
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $generator.GetBytes($buffer) } finally { $generator.Dispose() }
    return ,$buffer
}

function ConvertTo-GzipBytes([byte[]]$Plain) {
    $memory = New-Object IO.MemoryStream
    $gzip = New-Object IO.Compression.GZipStream($memory, [IO.Compression.CompressionLevel]::Optimal, $true)
    try { $gzip.Write($Plain, 0, $Plain.Length) } finally { $gzip.Dispose() }
    [byte[]]$result = $memory.ToArray()
    $memory.Dispose()
    return ,$result
}

function Get-DerivedKey([byte[]]$Master, [string]$Label) {
    $hmac = [Security.Cryptography.HMACSHA256]::new($Master)
    try { return ,$hmac.ComputeHash([Text.Encoding]::UTF8.GetBytes($Label)) } finally { $hmac.Dispose() }
}

function Protect-AesCbc([byte[]]$Plain, [byte[]]$Key, [byte[]]$Iv, [switch]$CompressFirst) {
    [byte[]]$inputBytes = $Plain
    if ($CompressFirst) { [byte[]]$inputBytes = ConvertTo-GzipBytes $Plain }
    $aes = [Security.Cryptography.Aes]::Create()
    $aes.KeySize = 256
    $aes.Mode = [Security.Cryptography.CipherMode]::CBC
    $aes.Padding = [Security.Cryptography.PaddingMode]::PKCS7
    $aes.Key = $Key
    $aes.IV = $Iv
    $encryptor = $aes.CreateEncryptor()
    try { [byte[]]$cipher = $encryptor.TransformFinalBlock($inputBytes, 0, $inputBytes.Length) }
    finally { $encryptor.Dispose(); $aes.Dispose() }
    return ,$cipher
}

function New-OpaqueName {
    $letters = 'abcdefghijklmnopqrstuvwxyz'
    $all = 'abcdefghijklmnopqrstuvwxyz0123456789'
    $chars = @($letters[(Get-Random -Minimum 0 -Maximum $letters.Length)])
    foreach ($ignored in 1..6) { $chars += $all[(Get-Random -Minimum 0 -Maximum $all.Length)] }
    return '$' + (-join $chars)
}

$sourceBytes = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $SourcePath))
$sourceText = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $SourcePath), [Text.Encoding]::UTF8)
$sourceBytes = [Text.Encoding]::UTF8.GetBytes($sourceText)

# ---------- 内层 B：GZip → 循环异或掩码 → AES-256-CBC，标签先于解密校验 ----------
$keyB = New-RandomBytes 32
$ivB = New-RandomBytes 16
[byte[]]$compressedFinal = ConvertTo-GzipBytes $sourceBytes
[byte[]]$maskB = New-RandomBytes 113
[byte[]]$masked = New-Object byte[] $compressedFinal.Length
for ($i = 0; $i -lt $compressedFinal.Length; $i++) { $masked[$i] = $compressedFinal[$i] -bxor $maskB[$i % $maskB.Length] }
$keyBEnc = Get-DerivedKey $keyB 'AQ2-B-ENC'
$keyBMac = Get-DerivedKey $keyB 'AQ2-B-MAC'
[byte[]]$cipherB = Protect-AesCbc -Plain $masked -Key $keyBEnc -Iv $ivB
[byte[]]$signedB = New-Object byte[] (16 + $cipherB.Length)
[Array]::Copy($ivB, 0, $signedB, 0, 16)
[Array]::Copy($cipherB, 0, $signedB, 16, $cipherB.Length)
$macB = [Security.Cryptography.HMACSHA256]::new($keyBMac)
try { [byte[]]$tagB = $macB.ComputeHash($signedB) } finally { $macB.Dispose() }
if ($env:AQ2_DUMP_DIR) {
    [void][IO.Directory]::CreateDirectory($env:AQ2_DUMP_DIR)
    [IO.File]::WriteAllText((Join-Path $env:AQ2_DUMP_DIR 'builder_b.txt'), ("keyB=" + [Convert]::ToHexString($keyB) + "`nivB=" + [Convert]::ToHexString($ivB) + "`ntagB=" + [Convert]::ToHexString($tagB) + "`ncipherB=" + $cipherB.Length + "`n"))
}
[byte[]]$blobB = New-Object byte[] (48 + $cipherB.Length)
[Array]::Copy($ivB, 0, $blobB, 0, 16)
[Array]::Copy($tagB, 0, $blobB, 16, 32)
[Array]::Copy($cipherB, 0, $blobB, 48, $cipherB.Length)

# ---------- 内层 A：把解码阶段 B 的加载器本身也加密，成品中不出现其明文 ----------
$chunksB = @()
for ($i = 0; $i -lt 4; $i++) { $chunksB += [Convert]::ToHexString($keyB, $i * 8, 8) }
$orderB = @(2, 0, 3, 1)
$shownB = @($chunksB[$orderB[0]], $chunksB[$orderB[1]], $chunksB[$orderB[2]], $chunksB[$orderB[3]])
$decodeOrderB = @()
for ($i = 0; $i -lt 4; $i++) { $decodeOrderB += [Array]::IndexOf($orderB, $i) }
$globalName = 'AQ2X_' + [Convert]::ToHexString((New-RandomBytes 6))
$names = @()
for ($i = 0; $i -le 32; $i++) { $names += New-OpaqueName }

$stage1Template = @'
@@V0@@=Get-Variable -Name '@@GLOBAL@@' -ValueOnly -Scope Global
@@V1@@=[BitConverter]::ToUInt32(@@V0@@,0)
@@V2@@=4+[int]@@V1@@
@@V3@@=@@V0@@.Length-@@V2@@
@@V4@@=New-Object byte[] @@V3@@
[Array]::Copy(@@V0@@,@@V2@@,@@V4@@,0,@@V3@@)
Set-Variable -Name '@@GLOBAL@@' -Value $null -Scope Global
@@V5@@=New-Object byte[] 16
[Array]::Copy(@@V4@@,0,@@V5@@,0,16)
@@V6@@=New-Object byte[] 32
[Array]::Copy(@@V4@@,16,@@V6@@,0,32)
@@V7@@=@@V4@@.Length-48
@@V8@@=New-Object byte[] @@V7@@
[Array]::Copy(@@V4@@,48,@@V8@@,0,@@V7@@)
@@V9@@=@('@@K0@@','@@K1@@','@@K2@@','@@K3@@')
@@V10@@=@(@@ORDER@@)
@@V11@@=New-Object byte[] 32
for(@@V12@@=0;@@V12@@ -lt 4;@@V12@@++){@@V14@@=@@V9@@[@@V10@@[@@V12@@]];for(@@V13@@=0;@@V13@@ -lt 8;@@V13@@++){@@V11@@[@@V12@@*8+@@V13@@]=[Convert]::ToByte(@@V14@@.Substring(@@V13@@*2,2),16)}}
@@V15@@=[Security.Cryptography.HMACSHA256]::new(@@V11@@)
@@V16@@=@@V15@@.ComputeHash([Text.Encoding]::UTF8.GetBytes('AQ2-'+'B-ENC'))
@@V17@@=[Security.Cryptography.HMACSHA256]::new(@@V11@@)
@@V18@@=@@V17@@.ComputeHash([Text.Encoding]::UTF8.GetBytes('AQ2-'+'B-MAC'))
@@V19@@=New-Object byte[] (16+@@V7@@)
[Array]::Copy(@@V5@@,0,@@V19@@,0,16)
[Array]::Copy(@@V8@@,0,@@V19@@,16,@@V7@@)
@@V20@@=[Security.Cryptography.HMACSHA256]::new(@@V18@@)
@@V21@@=@@V20@@.ComputeHash(@@V19@@)
@@V22@@=0
for(@@V12@@=0;@@V12@@ -lt 32;@@V12@@++){@@V22@@=@@V22@@ -bor (@@V21@@[@@V12@@] -bxor @@V6@@[@@V12@@])}
if(@@V22@@ -ne 0){throw 'AQ2-B'}
@@V23@@=[Security.Cryptography.Aes]::Create()
@@V23@@.KeySize=256
@@V23@@.Mode=[Security.Cryptography.CipherMode]::CBC
@@V23@@.Padding=[Security.Cryptography.PaddingMode]::PKCS7
@@V23@@.Key=@@V16@@
@@V23@@.IV=@@V5@@
@@V24@@=@@V23@@.CreateDecryptor()
try{@@V25@@=@@V24@@.TransformFinalBlock(@@V8@@,0,@@V7@@)}finally{@@V24@@.Dispose();@@V23@@.Dispose()}
@@V26@@='@@MASK@@'
@@V27@@=[int](@@V26@@.Length/2)
@@V28@@=New-Object byte[] @@V27@@
for(@@V12@@=0;@@V12@@ -lt @@V27@@;@@V12@@++){@@V28@@[@@V12@@]=[Convert]::ToByte(@@V26@@.Substring(@@V12@@*2,2),16)}
for(@@V12@@=0;@@V12@@ -lt @@V25@@.Length;@@V12@@++){@@V25@@[@@V12@@]=[byte](@@V25@@[@@V12@@] -bxor @@V28@@[@@V12@@ % @@V27@@])}
@@V29@@=New-Object IO.MemoryStream(,@@V25@@)
@@V30@@=New-Object IO.Compression.GZipStream(@@V29@@,[IO.Compression.CompressionMode]::Decompress)
@@V31@@=New-Object IO.StreamReader(@@V30@@,[Text.Encoding]::UTF8,$true)
try{@@V32@@=@@V31@@.ReadToEnd()}finally{@@V31@@.Dispose();@@V30@@.Dispose();@@V29@@.Dispose()}
& ([ScriptBlock]::Create(@@V32@@)) @args
'@
$stage1 = $stage1Template
for ($i = 0; $i -le 32; $i++) { $stage1 = $stage1.Replace("@@V$i@@", $names[$i]) }
$stage1 = $stage1.Replace('@@GLOBAL@@', $globalName).Replace('@@ORDER@@', ($decodeOrderB -join ',')).Replace('@@MASK@@', [Convert]::ToHexString($maskB))
for ($i = 0; $i -lt 4; $i++) { $stage1 = $stage1.Replace("@@K$i@@", $shownB[$i]) }
$stage1 = (($stage1 -split "`r?`n") | Where-Object { $_.Trim().Length -gt 0 }) -join "`r`n"
if ($env:AQ2_TRACE) {
    $traceCode = "Write-Output ('TRACE_KEY='+[Convert]::ToHexString($($names[11])));Write-Output ('TRACE_TAG='+[Convert]::ToHexString($($names[21])));throw 'AQ2-B'"
    $stage1 = $stage1.Replace("throw 'AQ2-B'", $traceCode)
}

$keyA = New-RandomBytes 32
$ivA = New-RandomBytes 16
[byte[]]$stage1Bytes = [Text.Encoding]::UTF8.GetBytes($stage1)
$keyAEnc = Get-DerivedKey $keyA 'AQ2-A-ENC'
$keyAMac = Get-DerivedKey $keyA 'AQ2-A-MAC'
[byte[]]$cipherA = Protect-AesCbc -Plain $stage1Bytes -Key $keyAEnc -Iv $ivA -CompressFirst
[byte[]]$signedA = New-Object byte[] (16 + $cipherA.Length)
[Array]::Copy($ivA, 0, $signedA, 0, 16)
[Array]::Copy($cipherA, 0, $signedA, 16, $cipherA.Length)
$macA = [Security.Cryptography.HMACSHA256]::new($keyAMac)
try { [byte[]]$tagA = $macA.ComputeHash($signedA) } finally { $macA.Dispose() }
[byte[]]$blobA = New-Object byte[] (52 + $cipherA.Length)
[Array]::Copy([Text.Encoding]::ASCII.GetBytes('AQ2A'), 0, $blobA, 0, 4)
[Array]::Copy($ivA, 0, $blobA, 4, 16)
[Array]::Copy($tagA, 0, $blobA, 20, 32)
[Array]::Copy($cipherA, 0, $blobA, 52, $cipherA.Length)

# 外层容器把两段密文串在一起，开头 4 字节是 A 密文的长度。
[byte[]]$container = New-Object byte[] (4 + $blobA.Length + $blobB.Length)
[Array]::Copy([BitConverter]::GetBytes([uint32]$blobA.Length), 0, $container, 0, 4)
[Array]::Copy($blobA, 0, $container, 4, $blobA.Length)
[Array]::Copy($blobB, 0, $container, 4 + $blobA.Length, $blobB.Length)

# 数据区不是标准 Base64，而是每次构建都随机置换的 64 字符表；加载器逆映射后解码。
$standard = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
$alphabetChars = $standard.ToCharArray()
for ($i = 63; $i -gt 0; $i--) {
    $j = Get-Random -Minimum 0 -Maximum ($i + 1)
    $tmp = $alphabetChars[$i]; $alphabetChars[$i] = $alphabetChars[$j]; $alphabetChars[$j] = $tmp
}
$alphabet = -join $alphabetChars
$std64 = [Convert]::ToBase64String($container)
$chars = New-Object 'char[]' $std64.Length
for ($i = 0; $i -lt $std64.Length; $i++) {
    $index = $standard.IndexOf($std64[$i])
    if ($index -ge 0) { $chars[$i] = $alphabet[$index] } else { $chars[$i] = $std64[$i] }
}
$encodedData = -join $chars
$dataLines = for ($i = 0; $i -lt $encodedData.Length; $i += 109) { $encodedData.Substring($i, [Math]::Min(109, $encodedData.Length - $i)) }
$marker = '#<AQ2:' + [Convert]::ToHexString((New-RandomBytes 4)) + '>'
$workerMarker = 'AQ_WORKER_VPLUS_5E7C9D1A'

# ---------- 最外层 A 解码阶段：自定义字符表 → 容器 → 校验/解密阶段 B 加载器 ----------
$stage0Template = @'
$u=$env:AQ_SELF
$t=[IO.File]::ReadAllText($u,[Text.Encoding]::UTF8)
$mk='@@MARKER@@'
$d=$t.Substring($t.LastIndexOf($mk)+$mk.Length) -replace '\s',''
$al='@@ALPHA@@'
$st='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
$mp=@{}
for($i=0;$i -lt 64;$i++){$mp[$al[$i]]=$st[$i]}
$oa=New-Object 'char[]' $d.Length
for($i=0;$i -lt $d.Length;$i++){$c=$d[$i];if($c -eq '='){$oa[$i]='='}else{$oa[$i]=$mp[$c]}}
[byte[]]$bl=[Convert]::FromBase64String((-join $oa))
$global:@@GLOBAL@@=$bl
$la=[BitConverter]::ToUInt32($bl,0)
$ba=New-Object byte[] $la
[Array]::Copy($bl,4,$ba,0,$la)
$iv=New-Object byte[] 16
[Array]::Copy($ba,4,$iv,0,16)
$tg=New-Object byte[] 32
[Array]::Copy($ba,20,$tg,0,32)
$cl=$ba.Length-52
$ct=New-Object byte[] $cl
[Array]::Copy($ba,52,$ct,0,$cl)
$kk=[Convert]::FromBase64String('@@KA@@')
$he=[Security.Cryptography.HMACSHA256]::new($kk)
$ek=$he.ComputeHash([Text.Encoding]::UTF8.GetBytes('AQ2-'+'A-ENC'))
$hm=[Security.Cryptography.HMACSHA256]::new($kk)
$wk=$hm.ComputeHash([Text.Encoding]::UTF8.GetBytes('AQ2-'+'A-MAC'))
$sg=New-Object byte[] (16+$cl)
[Array]::Copy($iv,0,$sg,0,16)
[Array]::Copy($ct,0,$sg,16,$cl)
$hv=[Security.Cryptography.HMACSHA256]::new($wk)
$ex=$hv.ComputeHash($sg)
$df=0
for($i=0;$i -lt 32;$i++){$df=$df -bor ($ex[$i] -bxor $tg[$i])}
if($df -ne 0){throw 'AQ2-A'}
$aa=[Security.Cryptography.Aes]::Create()
$aa.KeySize=256
$aa.Mode=[Security.Cryptography.CipherMode]::CBC
$aa.Padding=[Security.Cryptography.PaddingMode]::PKCS7
$aa.Key=$ek
$aa.IV=$iv
$dc=$aa.CreateDecryptor()
try{[byte[]]$cp=$dc.TransformFinalBlock($ct,0,$ct.Length)}finally{$dc.Dispose();$aa.Dispose()}
$ms=New-Object IO.MemoryStream(,$cp)
$gz=New-Object IO.Compression.GZipStream($ms,[IO.Compression.CompressionMode]::Decompress)
$rd=New-Object IO.StreamReader($gz,[Text.Encoding]::UTF8,$true)
try{$s1=$rd.ReadToEnd()}finally{$rd.Dispose();$gz.Dispose();$ms.Dispose()}
& ([ScriptBlock]::Create($s1)) @args
'@
$stage0 = $stage0Template.Replace('@@MARKER@@', $marker).Replace('@@ALPHA@@', $alphabet).Replace('@@GLOBAL@@', $globalName).Replace('@@KA@@', [Convert]::ToBase64String($keyA))
$stage0 = (($stage0 -split "`r?`n") | Where-Object { $_.Trim().Length -gt 0 }) -join "`r`n"
if ($env:AQ2_DUMP_DIR) {
    [void][IO.Directory]::CreateDirectory($env:AQ2_DUMP_DIR)
    [IO.File]::WriteAllText((Join-Path $env:AQ2_DUMP_DIR 'stage1.txt'), $stage1, [Text.UTF8Encoding]::new($false))
    [IO.File]::WriteAllText((Join-Path $env:AQ2_DUMP_DIR 'stage0.txt'), $stage0, [Text.UTF8Encoding]::new($false))
}

# 最外层把加载器 GZip 后经环境变量交给短引导；命令行保留进程标记，参数由 %* 原样传入。
[byte[]]$stage0Bytes = [Text.Encoding]::UTF8.GetBytes($stage0)
[byte[]]$stage0Gzip = ConvertTo-GzipBytes $stage0Bytes
$stage0B64 = [Convert]::ToBase64String($stage0Gzip)
$outerCommand = '$z=New-Object IO.MemoryStream(,[Convert]::FromBase64String($env:AQ2P));$g=New-Object IO.Compression.GZipStream($z,[IO.Compression.CompressionMode]::Decompress);$r=New-Object IO.StreamReader($g,[Text.Encoding]::UTF8);$q=$r.ReadToEnd();$r.Dispose();$g.Dispose();$z.Dispose();& ([ScriptBlock]::Create($q)) %* #' + $workerMarker

# 保留原文件前两行 rem 恢复说明，其余改为纯 cmd 头；PowerShell 只执行 -EncodedCommand，无需解析批处理。
$headerLines = [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $HeaderPath), [Text.Encoding]::UTF8)
if ($headerLines.Length -lt 2 -or -not $headerLines[0].StartsWith('rem ') -or -not $headerLines[1].StartsWith('rem ')) { throw '原文件前两行不是 rem 注释。' }
$nl = "`r`n"
$batch = @"
@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "AQ_SELF=%~f0"
set "AQ2P=$stage0B64"
where pwsh.exe >nul 2>nul
if errorlevel 1 goto use_wps
start "" pwsh.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$outerCommand"
exit /b 0
:use_wps
start "" powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$outerCommand"
exit /b 0
"@
$batch = $batch.Replace("`r`n", "`n").Replace("`n", $nl)
$tail = $marker + $nl + ($dataLines -join $nl) + $nl
$fileText = $headerLines[0] + $nl + $headerLines[1] + $nl + $batch.TrimEnd() + $nl + $tail
[IO.File]::WriteAllText($OutputPath, $fileText, [Text.UTF8Encoding]::new($false))
$outputBytes = [IO.File]::ReadAllBytes($OutputPath)
$sha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($outputBytes))
Write-Output ("v0.2 built bytes={0}; source={1}; stage1={2}; stage0={3}; stage0gzip={4}; outerCommand={5}" -f $outputBytes.Length, $sourceBytes.Length, $stage1Bytes.Length, $stage0Bytes.Length, $stage0Gzip.Length, $outerCommand.Length)
Write-Output ("sha256=" + $sha)
Write-Output ("marker=" + $marker)
