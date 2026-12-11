# Bug report draft — Gemini UI infinitely recreates itself on devices without per-app locale support

> 可直接提交到 Google Issue Tracker / Gemini 应用内「发送反馈」。
> 建议附上 `adb logcat` 片段与屏幕录制。

---

**Title:** Gemini surface (`robin.main.MainActivity`) enters an infinite `Activity.recreate()` loop on devices that do not apply per-app locales (MIUI), making the UI unusable

**Component:** Google app / Gemini surface (`com.google.android.googlequicksearchbox`)

**Severity:** Critical for affected devices — the Gemini UI is completely unusable (screen flashes ~2×/second).

---

## Summary

On a Xiaomi device running MIUI, opening Gemini (`com.google.android.apps.bard`) causes the Google
app's Gemini activity (`com.google.android.apps.search.assistant.surfaces.voice.robin.main.MainActivity`)
to call `Activity.recreate()` roughly twice per second, forever. The UI never settles, so the app is
unusable.

The recreate is triggered by a locale check: the activity compares the locale from its intent extra
`primary_locale` with the locale actually in effect in `Resources`, and calls `recreate()` when they
differ. On MIUI the per-app locale is **not** applied (`cmd locale set-app-locales` has no effect on
`Resources`), so the two values can never become equal and the check loops indefinitely.

## Steps to reproduce

1. Use a Xiaomi device with MIUI (tested: Android 16, MIUI OS3.0.307.0.WONCNXM).
2. Install Gemini and open it.
3. Observe the screen flashing; `adb logcat` shows a repeating cycle (see below).

Repro is deterministic — 100% of launches.

## Expected behavior

Gemini opens normally and stays on screen.

## Actual behavior

The activity relaunches ~2× per second; the UI is unusable.

## Evidence

```
I aoip          : Recreate activity due to old locale %s to %s
I aoiv          : Primary locale found %s
I ActivityThread: Schedule relaunch activity: com.google.android.googlequicksearchbox/
                  com.google.android.apps.search.assistant.surfaces.voice.robin.main.MainActivity
I WindowManager : finishDrawing of relaunch: Window{…}
I aoip          : #onDestroy: remove destroyed activity
```

Counted occurrences of `Recreate activity due to old locale`:

| Observation window | Count |
|---|---|
| 12 s | 33 |
| 18 s | 37 |
| 20 s | 41 |
| 25 s | 50 |

Additional observations that isolate the trigger:

* Launching the same activity directly (`am start -n …robin.main.MainActivity`) does **not** loop —
  the loop only happens on the Gemini-app → Google-app launch path, i.e. when the intent carries
  the `primary_locale` extra.
* The activity's resolved configuration reports the system locale (`zh_CN`) — it never changes to the
  requested locale, which is why the comparison keeps failing.
* Changing the **system** locale to zh-CN, en-US, ja-JP and zh-Hans-CN does not help (all four still
  loop), so the expected locale is not simply the system locale.
* Setting the **per-app** locale for the Google app (`cmd locale set-app-locales`) has no effect on
  `Resources` on this device — MIUI does not implement per-app locales.
* Reinstalling Gemini (both a clean uninstall/reinstall and a Play Store reinstall) does not help.

## Why this is a regression class worth fixing on Google's side

`Activity.recreate()` is only a valid strategy if the requested locale can actually be applied. On
devices whose OEM does not implement per-app locales, the retry condition can never be satisfied, so
the app spins forever. Suggested hardening (any one of these fixes it):

1. Only `recreate()` once per activity instance (track that a recreate was already attempted).
2. If after the recreate the locale still does not match, stop retrying and continue with the
   current locale.
3. Verify `LocaleManager.setApplicationLocales()` actually took effect before deciding to recreate.

## Device / app information

```
Device            : Xiaomi 25060RK16C (codename dali)
Android           : 16
ROM               : MIUI OS3.0.307.0.WONCNXM (V816)
Google app        : com.google.android.googlequicksearchbox 17.82.15.ve.arm64
Gemini            : com.google.android.apps.bard 1.0.1029085851
Locale            : zh-CN (system), no per-app locale configured
Accessibility/root: root present (KernelSU) — not required to reproduce; repro observed before root
                    modifications were made to any Google component
```

## Workaround in use

A local LSPosed hook makes `aoip.d()` a no-op (the obfuscated class containing the locale check),
which stops the recreate loop; Gemini then works normally. Source:
https://github.com/OctoberaYours/geminifix

---

**Attachments to add before submitting:** `logcat` excerpt (30 s around launch), screen recording of
the flashing UI, `dumpsys activity activities` snippet showing `ResolvedOverrideConfiguration`
locale list.
