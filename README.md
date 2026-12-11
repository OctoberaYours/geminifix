# geminifix

**让 Gemini 在 MIUI / 不支持 per-app locale 的系统上不再闪屏。**

一个极小的 LSPosed 模块：只 hook Google 应用里那一个做 locale 检查的方法，让它不再
无限 `recreate()`。

```
模块包名 : com.dsh.geminifix
APK 大小 : 12.7 KB
作用范围 : 仅 com.google.android.googlequicksearchbox
许可协议 : MIT
```

---

## 问题

在部分设备（实测小米 / MIUI，Android 16）上打开 Gemini（`com.google.android.apps.bard`）
后界面**每秒约重建 2 次**，看起来就是疯狂闪屏，完全无法使用。

日志链条（每轮约 0.5 秒循环一次）：

```
I aoip          : Recreate activity due to old locale %s to %s
I ActivityThread: Schedule relaunch activity: com.google.android.googlequicksearchbox/
                  com.google.android.apps.search.assistant.surfaces.voice.robin.main.MainActivity
I WindowManager : finishDrawing of relaunch: Window{…}
I aoip          : #onDestroy: remove destroyed activity
```

## 根因

Google 应用里的 Gemini 界面（`robin.main.MainActivity`）在启动时会：

1. 从 intent 里读出**期望语言**（extra key `primary_locale`）；
2. 与**当前 Resources 实际生效的语言**比较；
3. 不相等就调用 `activity.recreate()`，指望重启后语言会变。

但 MIUI 并不应用 per-app locale（`cmd locale set-app-locales` 设了也不生效），
所以 `recreate()` 之后实际语言**永远不会变** ⇒ 下一轮判断还是不相等 ⇒ 死循环。

反编译定位（`dexdump -d`，Google 应用 `classes12.dex`，`string@7d02`）：

```
class Laoip;  method d()V
  iget-object v0, v8, Laoip;.h:Lvh;          ← 持有的 Activity 引用（vh = 混淆后的 Activity 子类）
  const-string v3, "Recreate activity due to old locale %s to %s"
  invoke-virtual {v0}, Lvh;.recreate:()V     ← 死循环源头
```

> 混淆类名随版本变化。2026-12-01 的同类是 `anyp`，本次是 `aoip`。
> Google 应用更新后若复发，按 [docs/ANALYSIS.md](docs/ANALYSIS.md) 的步骤重新定位即可。

## 这个模块做了什么

```java
Class<?> target = Class.forName("aoip", false, lpparam.classLoader);
Method  method = target.getDeclaredMethod("d");     // 精确签名：d()V
XposedBridge.hookMethod(method, XC_MethodReplacement.DO_NOTHING);
```

把 `aoip.d()` 整体换成空实现 ⇒ 永远不会 `recreate()` ⇒ 不再闪。
Gemini 的其他功能（登录、对话、图像、语音）全部不受影响。

## 安全性设计

| 措施 | 说明 |
|---|---|
| 作用域 | LSPosed scope 只勾选 `com.google.android.googlequicksearchbox`，其它进程 `return` |
| 精确挂载 | 用 `getDeclaredMethod("d")` 拿到**无参、返回 void** 的那一个方法，不用 `hookAllMethods` 扫同名方法 |
| 异常兜底 | 全流程 `try/catch`，异常只写 LSPosed 日志，绝不向应用抛出 |
| 找不到就退出 | 类/方法不存在时什么都不做，应用按原样运行 |
| 可随时关闭 | LSPosed 管理器里关掉开关或卸载模块即可恢复原状 |

## 安装

1. 设备需要 **root + LSPosed**（Zygisk 版或 KernelSU 版均可）。
2. 安装 [`release/geminifix-1.0.apk`](release/geminifix-1.0.apk)（或自行编译）。
3. 打开 **LSPosed 管理器 → 模块 → Gemini 不闪 → 启用**。
4. **作用域只勾 `Google`（com.google.android.googlequicksearchbox）**。
5. 重启手机（或强制停止 Google 应用）。
6. 打开 Gemini 验证。

## 验证方法

```bash
# 1) 确认 hook 生效（LSPosed 日志里应有这一行）
adb shell su -c "grep -h geminifix /data/adb/lspd/log/*.log | tail -3"
#   [geminifix] hooked aoip.d()V

# 2) 确认不再重建：清日志 → 打开 Gemini → 等 20 秒 → 统计
adb logcat -c
adb shell am start -n com.google.android.apps.bard/com.google.android.apps.bard.shellapp.BardEntryPointActivity
sleep 20 && adb logcat -d | grep -c "Recreate activity due to old locale"
#   修好前：33~50 次；修好后：0
```

## 自行编译

全离线，只需 JDK + Android SDK build-tools（无需联网、无需 Gradle）：

```powershell
.\scripts\build.ps1 `
  -Jdk     "C:\path\to\jdk17" `
  -BuildTools "C:\path\to\sdk\build-tools\36.0.0" `
  -AndroidJar "C:\path\to\sdk\platforms\android-36\android.jar"
```

产物：`build\geminifix.apk`（用 `build\geminifix.jks` 自签名，脚本首次运行会自动生成）。

## 已排除的其他原因

| 尝试 | 结果 |
|---|---|
| 完全卸载 + 离线重装 Gemini | 仍闪（41 次/20s） |
| 从 Play 商店重装 Gemini | 仍闪（33 次/12s） |
| 清 Gemini 应用数据 | 仍闪 |
| per-app 语言设为 zh-CN / en-US / zh / en | 仍闪（MIUI 不应用 per-app locale） |
| 系统语言切 zh-CN / en-US / ja-JP / zh-Hans-CN | 全部仍闪 ⇒ 期望语言不是这些 |
| 把 dex 里 `primary_locale` 字符串改名 + bind mount + 清 oat | 应用正常但循环仍在 ⇒ 该版本判据不依赖这个 key |

详见 [docs/ANALYSIS.md](docs/ANALYSIS.md)。

## 给 Google 的 bug 报告

英文报告草稿在 [docs/BUG-REPORT-GOOGLE.md](docs/BUG-REPORT-GOOGLE.md)，可直接提交到
Google Issue Tracker / Gemini 应用内「发送反馈」。

## License

[MIT](LICENSE) © 2026 OctoberaYours
