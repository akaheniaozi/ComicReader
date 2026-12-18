package comic.reader;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.graphics.drawable.Icon;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.WindowManager;
import android.widget.Toast;
import java.lang.ref.WeakReference;
import java.util.Collections;

/** Optional launcher action. No wake lock or background service. */
public final class ReadingTimer {
    private static final String ACTION = "comic.reader.TOGGLE_READING_TIMER";
    private static final int KEEP = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON;
    private static final long HALF_HOUR = 30 * 60 * 1000L;
    private static boolean scheduled;
    private static long end;
    private static final Handler ui = new Handler(Looper.getMainLooper());
    private static WeakReference<Activity> owner = new WeakReference<>(null);
    private static boolean added;
    private static final Runnable finish = new Runnable() {
        public void run() {
            Activity a = owner.get();
            if (a != null && added && !a.isDestroyed()) a.getWindow().clearFlags(KEEP);
            added = false;
            end = 0;
            owner.clear();
        }
    };

    public static void create(final Activity a, Bundle state) {
        if (Build.VERSION.SDK_INT < 25) return;
        if (!scheduled) {
            scheduled = true;
            final Context context = a.getApplicationContext();
            final Class<?> cls = a.getClass();
            ui.postDelayed(new Runnable() {
                public void run() {
                    new Thread(new Runnable() {
                        public void run() { Launcher.publish(context, cls); }
                    }, "ReaderShortcut").start();
                }
            }, 1600);
        }
        Intent intent = a.getIntent();
        if (state == null && intent != null &&
                (intent.getFlags() & Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0) {
            action(a, intent);
        }
    }

    public static void action(Activity a, Intent intent) {
        if (Build.VERSION.SDK_INT < 25 || intent == null || !ACTION.equals(intent.getAction())) return;
        boolean turnOn = end <= SystemClock.elapsedRealtime();
        ui.removeCallbacks(finish);
        finish.run();
        if (turnOn) {
            end = SystemClock.elapsedRealtime() + HALF_HOUR;
            attach(a);
        }
        Toast.makeText(a, turnOn ? "漫畫庫將保持亮屏 30 分鐘" : "已恢復自動熄屏", Toast.LENGTH_SHORT).show();
    }

    public static void attach(Activity a) {
        if (end == 0) return;
        long remaining = end - SystemClock.elapsedRealtime();
        ui.removeCallbacks(finish);
        if (remaining <= 0) { finish.run(); return; }
        if (owner.get() != a) {
            Activity previous = owner.get();
            if (previous != null && added && !previous.isDestroyed()) previous.getWindow().clearFlags(KEEP);
            owner = new WeakReference<>(a);
            added = (a.getWindow().getAttributes().flags & KEEP) == 0;
        }
        if (added) a.getWindow().addFlags(KEEP);
        ui.postDelayed(finish, remaining);
    }

    // Isolate API 25 classes for Android 7.0.
    private static final class Launcher {
        static void publish(Context context, Class<?> cls) {
            try {
                ShortcutManager sm = context.getSystemService(ShortcutManager.class);
                if (sm == null) return;
                String id = "reading_timer_30";
                for (ShortcutInfo shortcut : sm.getDynamicShortcuts()) {
                    if (id.equals(shortcut.getId())) return;
                }
                Intent i = new Intent(context, cls).setAction(ACTION)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
                ShortcutInfo entry = new ShortcutInfo.Builder(context, id)
                    .setShortLabel("亮屏 30 分鐘")
                    .setLongLabel("亮屏 30 分鐘／取消")
                    .setIcon(Icon.createWithResource(context, android.R.drawable.ic_menu_recent_history))
                    .setIntent(i).build();
                sm.addDynamicShortcuts(Collections.singletonList(entry));
            } catch (RuntimeException unavailable) {
                // Some launchers or managed devices disable shortcuts.
            }
        }
    }
}
