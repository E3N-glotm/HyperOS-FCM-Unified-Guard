// SPDX-License-Identifier: GPL-3.0-only
package io.github.e3n.fcmu.pk;

import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import io.github.e3n.fcmu.pk.PowerKeeperRuntimePolicy.Installer;
import io.github.e3n.fcmu.pk.PowerKeeperRuntimePolicy.Interceptor;
import io.github.e3n.fcmu.pk.PowerKeeperRuntimePolicy.Proceed;

/** A separate semantic gate from the DNS and Doze hooks. */
final class SleepNetworkPolicy implements Interceptor {
    static final String CONTROLLER =
            "com.miui.powerkeeper.statemachine.PhoneSleepModeController";
    // Audited private static (IZ)V. Called for resolved OEM applications
    // before the sleep broadcast. A different APK needs independent review.
    private static final String VERIFIED_APK =
            "164f2b6271eef11afaf5c97984011f01329173099accf69bada3b815a26cbd44";
    // Sleep-path candidate for the exact HyperOS 4.0.8.0.XPCCNXM APK.
    // This fingerprint is intentionally not a claim about any DNS handler.
    private static final String VERIFIED_SLEEP_APK_OS408 =
            "0f6b1b790a81b9c4a641bd0fd3b9a93151b831a270be36fe5b685b53182ceb5b";

    interface Environment {
        int exclusiveGmsUid();
        long elapsedMillis();
        void audit(String event);
    }

    static String install(ClassLoader loader, String apkHash, Installer hooks, Environment env) {
        if (!VERIFIED_APK.equals(apkHash) && !VERIFIED_SLEEP_APK_OS408.equals(apkHash))
            return "unverified_apk";
        if (loader == null || hooks == null || env == null) return "unavailable";
        try {
            Class<?> cls = Class.forName(CONTROLLER, false, loader);
            Method m = cls.getDeclaredMethod("onSleepModeWhitelistChange", int.class, boolean.class);
            int flags = m.getModifiers();
            if (!Modifier.isPrivate(flags) || !Modifier.isStatic(flags) ||
                    m.getReturnType() != void.class || m.isSynthetic() || Modifier.isNative(flags))
                return "invalid_signature";
            m.setAccessible(true);
            return hooks.hook(m, new SleepNetworkPolicy(env)) ? "hook_installed" : "hook_failed";
        } catch (Throwable ignored) {
            return "unavailable";
        }
    }

    private final Environment env;
    private long lastRequest = -1;
    private SleepNetworkPolicy(Environment env) { this.env = env; }

    @Override public Object onInvoke(Object receiver, Object[] args, Proceed original) throws Throwable {
        // An empty OEM set must stay empty: the framework only turns on its
        // sleep chain if the set is non-empty. Never seed it at boot or on
        // an arbitrary screen-off event. Preserve the OEM exception path.
        Object result = original.call(receiver, args);
        if (receiver != null || args == null || args.length != 2 ||
                !(args[0] instanceof Integer) || !Boolean.TRUE.equals(args[1])) return result;
        int allowed = (Integer) args[0];
        if (allowed < 0 || allowed >= 100000) return result;
        try {
            extendExistingSet(allowed, original);
        } catch (Throwable ignored) {
            // The optional request or diagnostic cannot abort the OEM loop.
            try { env.audit("sleep_network=extra_failed"); } catch (Throwable unused) { }
        }
        return result;
    }

    private synchronized void extendExistingSet(int allowed, Proceed original) throws Throwable {
        long now = env.elapsedMillis();
        // Collapse the vendor's loop, never cache a UID across sleep cycles.
        if (lastRequest >= 0 && now >= lastRequest && now - lastRequest < 1000) return;
        int uid = env.exclusiveGmsUid();
        if (uid < 10000 || uid > 19999) return;
        if (uid != allowed) {
            // Call the LSPlant backup, not the hooked method. The framework
            // owns per-user expansion and clears its own set upon wake.
            original.call(null, new Object[] { Integer.valueOf(uid), Boolean.TRUE });
        }
        lastRequest = now;
        // The OEM wrapper is void and can swallow Binder failures. This is
        // evidence of a request only. The shell verifies actual membership.
        env.audit("sleep_network=requested uid=" + uid);
    }
}
