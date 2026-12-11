package com.dsh.geminifix;

import java.lang.reflect.Method;

import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.XC_MethodReplacement;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.callbacks.XC_LoadPackage.LoadPackageParam;

/**
 * 只针对 Google 应用（com.google.android.googlequicksearchbox）。
 *
 * 问题：Gemini 界面（robin.main.MainActivity）在 MIUI 上陷入
 *   "Recreate activity due to old locale" -> relaunch -> onDestroy -> 再 recreate
 * 死循环（每秒约 2 次），表现为疯狂闪屏。
 *
 * 反编译定位（classes12.dex，dexdump，string@7d02）：
 *   class Laoip;  method d()V
 *   方法体里：取 Laoip;.h:Lvh;（持有的 Activity 引用），比较 locale 不等后
 *   invoke-virtual {v0}, Lvh;.recreate:()V
 *   => aoip 是「控制器」而不是 Activity 本身；把 d() 整体置空即不再 recreate。
 *   （2026-12-01 的同类名是 anyp，Google 更新会改名，升级后需重新确认）
 *
 * 安全约束（用户要求：绝不能让模块把手机搞崩）：
 *   1) 只挂 Google 应用这一个包；
 *   2) 只挂 **精确签名** d()V（无参、void），不用 hookAllMethods 扫所有同名方法；
 *   3) 全流程 try/catch，异常只写日志；
 *   4) 找不到就什么都不做，应用按原样运行。
 */
public class Entry implements IXposedHookLoadPackage {

    private static final String GOOGLE_APP = "com.google.android.googlequicksearchbox";

    /** 已用 dexdump 核实的 locale-recreate 方法宿主类（混淆名，随版本变化）。 */
    private static final String[] LOCALE_OWNER_CLASSES = {"aoip"};

    @Override
    public void handleLoadPackage(LoadPackageParam lpparam) {
        try {
            if (lpparam == null || !GOOGLE_APP.equals(lpparam.packageName)) return;
            if (lpparam.classLoader == null) return;
            for (String className : LOCALE_OWNER_CLASSES) {
                try {
                    Class<?> target = Class.forName(className, false, lpparam.classLoader);
                    Method method = target.getDeclaredMethod("d");
                    if (method.getParameterTypes().length != 0 || method.getReturnType() != void.class) {
                        XposedBridge.log("[geminifix] skip " + className + ".d: unexpected signature");
                        continue;
                    }
                    XposedBridge.hookMethod(method, XC_MethodReplacement.DO_NOTHING);
                    XposedBridge.log("[geminifix] hooked " + className + ".d()V");
                } catch (Throwable inner) {
                    XposedBridge.log("[geminifix] skip " + className + ": " + inner);
                }
            }
        } catch (Throwable outer) {
            XposedBridge.log("[geminifix] entry failed: " + outer);
        }
    }
}
