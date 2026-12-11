# 离线编译 geminifix（不需要 Gradle、不需要联网）
#
# 用法：
#   .\scripts\build.ps1 -Jdk "C:\jdk17" -BuildTools "C:\sdk\build-tools\36.0.0" -AndroidJar "C:\sdk\platforms\android-36\android.jar"
#
# 产物：build\geminifix.apk（自签名；keystore 首次运行自动生成）

param(
    [Parameter(Mandatory = $true)][string]$Jdk,
    [Parameter(Mandatory = $true)][string]$BuildTools,
    [Parameter(Mandatory = $true)][string]$AndroidJar
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$build = Join-Path $repo 'build'
$stubOut = Join-Path $build 'stubclasses'
$clsOut = Join-Path $build 'classes'
$dexOut = Join-Path $build 'dex'
foreach ($d in $stubOut, $clsOut, $dexOut) {
    Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $d | Out-Null
}

$javac = Join-Path $Jdk 'bin\javac.exe'
$java = Join-Path $Jdk 'bin\java.exe'
$keytool = Join-Path $Jdk 'bin\keytool.exe'
$d8Jar = Join-Path $BuildTools 'lib\d8.jar'
$aapt2 = Join-Path $BuildTools 'aapt2.exe'
$zipalign = Join-Path $BuildTools 'zipalign.exe'
$apksigner = Join-Path $BuildTools 'apksigner.bat'

Write-Host '=== 1/6 编译 Xposed API stub（仅编译期使用，不进 APK）==='
$stubSrc = Get-ChildItem (Join-Path $repo 'stub') -Recurse -Filter '*.java' | ForEach-Object { $_.FullName }
& $javac -nowarn -encoding UTF-8 -source 8 -target 8 -classpath $AndroidJar -d $stubOut @stubSrc
if ($LASTEXITCODE -ne 0) { throw 'stub 编译失败' }

Write-Host '=== 2/6 编译模块 ==='
& $javac -nowarn -encoding UTF-8 -source 8 -target 8 `
    -classpath "$AndroidJar;$stubOut" -d $clsOut `
    (Join-Path $repo 'src\com\dsh\geminifix\Entry.java')
if ($LASTEXITCODE -ne 0) { throw '模块编译失败' }

Write-Host '=== 3/6 d8 转 dex ==='
& $java -cp $d8Jar com.android.tools.r8.D8 --release --min-api 29 --lib $AndroidJar `
    --output $dexOut (Join-Path $clsOut 'com\dsh\geminifix\Entry.class')
if ($LASTEXITCODE -ne 0) { throw 'd8 失败' }

Write-Host '=== 4/6 aapt2 生成 APK 骨架 + 塞入 classes.dex ==='
$unsigned = Join-Path $build 'geminifix-unsigned.apk'
Remove-Item $unsigned -Force -ErrorAction SilentlyContinue
& $aapt2 link -o $unsigned --manifest (Join-Path $repo 'AndroidManifest.xml') `
    -I $AndroidJar -A (Join-Path $repo 'assets') --min-sdk-version 29 --target-sdk-version 34
if ($LASTEXITCODE -ne 0) { throw 'aapt2 失败' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::Open($unsigned, 'Update')
[System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
    $zip, (Join-Path $dexOut 'classes.dex'), 'classes.dex') | Out-Null
$zip.Dispose()

Write-Host '=== 5/6 对齐 ==='
$aligned = Join-Path $build 'geminifix-aligned.apk'
& $zipalign -f -p 4 $unsigned $aligned
if ($LASTEXITCODE -ne 0) { throw 'zipalign 失败' }

Write-Host '=== 6/6 签名 ==='
$ks = Join-Path $build 'geminifix.jks'
if (-not (Test-Path $ks)) {
    & $keytool -genkeypair -keystore $ks -storepass geminifix -keypass geminifix `
        -alias geminifix -keyalg RSA -keysize 2048 -validity 10000 `
        -dname 'CN=GeminiFix, OU=OSS, O=OSS, L=CN, S=CN, C=CN' | Out-Null
}
$signed = Join-Path $build 'geminifix.apk'
Remove-Item $signed -Force -ErrorAction SilentlyContinue
& $apksigner sign --ks $ks --ks-pass pass:geminifix --key-pass pass:geminifix --out $signed $aligned
if ($LASTEXITCODE -ne 0) { throw 'apksigner 失败' }

Write-Host ''
Write-Host ("完成：" + $signed + "  (" + (Get-Item $signed).Length + " B)")
