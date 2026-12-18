// SPDX-License-Identifier: GPL-3.0-only
package io.github.e3n.fcmu.pk;

import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import io.github.e3n.fcmu.pk.PowerKeeperRuntimePolicy.*;

public final class SleepNetworkPolicyTest implements SleepNetworkPolicy.Environment, Installer, Proceed {
    private static final String APK = "164f2b6271eef11afaf5c97984011f01329173099accf69bada3b815a26cbd44";
    private static final String OS408_APK = "0f6b1b790a81b9c4a641bd0fd3b9a93151b831a270be36fe5b685b53182ceb5b";
    private final List<String> calls = new ArrayList<>();
    private final List<String> audit = new ArrayList<>();
    private Interceptor installed;
    private boolean reject, failExtra, failOriginal, failLookup;
    private long clock;
    private int uid = 10345;

    @Override public boolean hook(Method m, Interceptor hook) {
        check(m.getDeclaringClass().getName().equals(SleepNetworkPolicy.CONTROLLER));
        check(m.getName().equals("onSleepModeWhitelistChange"));
        check(m.getReturnType() == void.class);
        if (reject) return false;
        installed = hook;
        return true;
    }
    @Override public int exclusiveGmsUid() {
        if (failLookup) throw new IllegalStateException("package changed");
        return uid;
    }
    @Override public long elapsedMillis() { return clock; }
    @Override public void audit(String s) { audit.add(s); }
    @Override public Object call(Object self, Object[] args) {
        check(self == null);
        calls.add(args[0] + "=" + args[1]);
        if (failOriginal || (failExtra && args[0].equals(uid)))
            throw new IllegalStateException("framework failure");
        return null;
    }
    private static void check(boolean ok) { if (!ok) throw new AssertionError(); }
    private void send(int app, boolean add) throws Throwable {
        Object[] args = { app, add };
        check(installed.onInvoke(null, args, this) == null);
        check(args[0].equals(app) && args[1].equals(add));
    }
    private void expect(String... wanted) {
        if (!calls.equals(Arrays.asList(wanted)))
            throw new AssertionError(calls.toString() + " vs " + Arrays.toString(wanted));
        calls.clear();
    }
    private String install(String hash) {
        return SleepNetworkPolicy.install(getClass().getClassLoader(), hash, this, this);
    }
    private void run() throws Throwable {
        check(install(null).equals("unverified_apk"));
        check(install(APK + "x").equals("unverified_apk"));
        check(installed == null);
        reject = true;
        check(install(APK).equals("hook_failed"));
        reject = false;
        check(install(APK).equals("hook_installed"));
        expect(); // No bootstrap grant and no effect on an empty OEM set.
        send(1001, false); send(-1, true); send(110002, true);
        expect("1001=false", "-1=true", "110002=true");
        check(audit.isEmpty());
        send(1001, true); send(10499, true); send(10499, false);
        expect("1001=true", "10345=true", "10499=true", "10499=false");
        check(audit.size() == 1 && audit.get(0).equals("sleep_network=requested uid=10345"));
        clock += 10000;
        send(uid, true);
        expect("10345=true");
        for (int value : new int[] {-1, 0, 1000, 9999, 20000, 99001, 110001}) {
            uid = value;
            clock += 10000;
            send(10234, true);
            expect("10234=true");
        }
        uid = 10888;
        failLookup = true; send(1001, true); failLookup = false;
        expect("1001=true");
        failExtra = true; send(1001, true); failExtra = false;
        expect("1001=true", "10888=true");
        check(audit.get(audit.size()-1).equals("sleep_network=extra_failed"));
        failOriginal = true;
        try { send(10555, true); throw new AssertionError("lost OEM exception"); }
        catch (IllegalStateException expected) { }
        failOriginal = false;
        expect("10555=true");
        send(10234, true); expect("10234=true", "10888=true");
        clock += 24*60*60*1000;
        uid = 10777;
        send(10321, true); expect("10321=true", "10777=true");
        System.out.println("PASS sleep network: APK gate, real OEM signature, no bootstrap, UID changes, coalescing, exception isolation, repeated nights");
    }
    private void runExactOs408Candidate() throws Throwable {
        check(install(OS408_APK.substring(0, 63) + "0").equals("unverified_apk"));
        check(install(OS408_APK.toUpperCase(java.util.Locale.ROOT)).equals("unverified_apk"));
        check(installed == null);
        reject = true;
        check(install(OS408_APK).equals("hook_failed"));
        expect();
        reject = false;
        check(install(OS408_APK).equals("hook_installed"));
        expect(); // No startup request, even when this exact ROM is accepted.
        check(audit.isEmpty());
        send(1000, false);
        expect("1000=false");
        uid = -1; // Real entry returns -1 on nonexclusive/unknown GMS identity.
        send(1000, true);
        expect("1000=true");
        check(audit.isEmpty());
        uid = 10153;
        send(1000, true); send(10112, true);
        expect("1000=true", "10153=true", "10112=true");
        check(audit.size() == 1 && audit.get(0).equals("sleep_network=requested uid=10153"));
        send(10112, false);
        expect("10112=false");
        System.out.println("PASS exact OS4.0.8 sleep-only fingerprint: original preserved, boot and unknown UID no-op");
    }
    public static void main(String[] args) throws Throwable {
        new SleepNetworkPolicyTest().run();
        new SleepNetworkPolicyTest().runExactOs408Candidate();
    }
}
