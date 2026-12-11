# 根因分析：Gemini 界面在 MIUI 上无限 recreate

> 设备：Xiaomi 25060RK16C（dali）· Android 16 · MIUI OS3.0.307.0.WONCNXM
> Google 应用 17.82.15.ve.arm64 · Gemini 1.0.1029085851
> 复现时间：2026-12-11

## 1. 现象

打开 Gemini 后界面每秒重建约 2 次（闪屏），无法使用。Google 应用本身（搜索页）正常。

## 2. 日志链条

```
I aoip          : Recreate activity due to old locale %s to %s
I aoiv          : Primary locale found %s
I ActivityThread: Schedule relaunch activity: …robin.main.MainActivity
I WindowManager : finishDrawing of relaunch: Window{…}
I aoip          : #onDestroy: remove destroyed activity
（约 0.5 秒后重复）
```

实测计数：

| 场景 | Recreate 次数 |
|---|---|
| 打开 Gemini（前台） | 33 次 / 12s、37 次 / 18s、41 次 / 20s、50 次 / 25s |
| 直接 `am start` 该 MainActivity（不经 Gemini 应用） | **0 次**（没有 `primary_locale` extra，整段检查被跳过） |

⇒ 只有「Gemini 应用 → Google 应用」这条链会触发。

## 3. 反编译定位

`base.apk` 内 15 个 dex，只有 `classes12.dex` 含日志字符串：

```python
# 找含字符串的 dex
import zipfile
z = zipfile.ZipFile("base.apk")
for n in z.namelist():
    if n.endswith(".dex") and b"Recreate activity due to old locale" in z.read(n):
        print(n)          # → classes12.dex
```

```powershell
dexdump.exe -d classes12.dex > dump.txt
# 在 dump 里搜该字符串，命中：
#   48175e: 1a03 027d |00b9: const-string v3, "Recreate activity due to old locale %s to %s" // string@7d02
# 往上找到方法头：
#   name          : 'd'
#   type          : '()V'
#   access        : 0x0011 (PUBLIC FINAL)
# 所在类：
#   Class descriptor : 'Laoip;'
```

方法体关键片段：

```
4815ec: iget-object v0, v8, Laoip;.h:Lvh;         ← 持有的 Activity 引用
4816f2: const-string v1, "Deferring locale recreate: recreate is currently blocked"
48175e: const-string v3, "Recreate activity due to old locale %s to %s"
48177a: invoke-virtual {v0}, Lvh;.recreate:()V     ← 死循环源头
```

对应的高层逻辑（与 2026-12-01 版本一致）：

```java
void d() {
    LocaleList actual = activity.getResources().getConfiguration().getLocales();
    Locale expected = fromIntentExtra(activity.getIntent(), "primary_locale");
    if (expected == null) { log("Intent locale null, skipping the activity update"); return; }
    if (equal(actual.get(0), expected)) return;              // 相等 ⇒ 不动
    for (BooleanSupplier s : blockers) if (s.getAsBoolean()) { log("Deferring locale recreate"); return; }
    log("Recreate activity due to old locale %s to %s", actual.get(0), expected);
    activity.recreate();                                      // ← 重启后 actual 仍然不变 ⇒ 死循环
}
```

## 4. 为什么重装/改语言都没用

* `recreate()` 之后 `Resources` 的语言**没有变**（MIUI 忽略 per-app locale），所以下一轮判断依旧不相等。
* 期望语言既不是 zh-CN，也不是 en-US / ja-JP / zh-Hans-CN（四种系统语言全试过，都在闪）。
  期望值来自 Google 应用内部（`primary_locale` 字符串只出现在 Google 应用的 dex 里，
  Gemini 应用的 dex 里一处都没有），因此改系统语言无法满足它。

## 5. 最终修法

hook `Laoip;.d()V` 使其成为空实现 ⇒ 永不 `recreate()`。

```java
Class<?> target = Class.forName("aoip", false, classLoader);
Method method = target.getDeclaredMethod("d");            // 精确签名 d()V
XposedBridge.hookMethod(method, XC_MethodReplacement.DO_NOTHING);
```

验证结果：前台持续 60 秒，`Recreate` **0 次**、`FATAL` **0 次**，Gemini 界面正常渲染。

## 6. Google 应用更新后复发怎么办

混淆类名每次更新都可能变（`anyp` → `aoip`）。步骤：

1. 用 `adb shell pm path com.google.android.googlequicksearchbox` 找到 base.apk，拉到本地；
2. 用上面的 Python 片段找出含日志字符串的 dex；
3. `dexdump -d` 反汇编，搜 `Recreate activity due to old locale`，往上找
   `name : 'xxx'` 与 `Class descriptor : 'Lyyy;'`；
4. 修改 `src/com/dsh/geminifix/Entry.java` 的 `LOCALE_OWNER_CLASSES`，重新编译。

> 编译打包脚本见 `scripts/build.ps1`，全程离线。
