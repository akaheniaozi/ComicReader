package comic.reader;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;

/** Keep the original decoder's dimensions except on tall, narrow chapter pages. */
public final class PagePolicy {
    private PagePolicy() {}

    public static int limit(int requested) {
        return requested <= 0 ? 2400 : Math.min(requested, 4096);
    }

    public static int side(int w, int h, int requested, boolean page) {
        int base = limit(requested);
        // Leave thumbnails, normal spreads and low-resolution retries alone.
        if (!page || base < 1600 || w <= 0 || h <= base || h < 3L * w) return base;
        double ratio = (double) h / w;
        // Seek 720 px of readable width without enlarging the source. Extra pixels
        // are allowed only up to 2.16 MP (~8.24 MiB for ARGB_8888) and 4096 high.
        int target = (int) Math.min(720 * ratio, Math.sqrt(2160000 * ratio));
        return Math.max(base, Math.min(h, Math.min(target, Math.min(4096, base * 3 / 2))));
    }

    public static Bitmap fallback(byte[] data, int requested, boolean page) {
        BitmapFactory.Options opts = new BitmapFactory.Options();
        opts.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(data, 0, data.length, opts);
        int w = opts.outWidth, h = opts.outHeight;
        if (w <= 0 || h <= 0) return null;
        int max = side(w, h, requested, page);
        int sample = 1;
        while (Math.max(w, h) / sample > max && sample < (1 << 30)) sample *= 2;
        opts.inJustDecodeBounds = false;
        opts.inSampleSize = sample;
        opts.inPreferredConfig = Bitmap.Config.ARGB_8888;
        return BitmapFactory.decodeByteArray(data, 0, data.length, opts);
    }

    private static boolean visible(int argb) {
        return (argb >>> 24) > 8 && (argb & 0xf0f0f0) != 0;
    }

    public static boolean blank(Bitmap b) {
        // The common case still needs just one read. On black borders, avoid
        // thousands of getPixel calls. Keep every old sample plus an offset grid.
        if (visible(b.getPixel(0, 0))) return false;
        int w = b.getWidth(), h = b.getHeight();
        int dx = Math.max(1, w / 32), dy = Math.max(1, h / 32);
        int[] row = new int[w];
        for (int pass = 0; pass < 2; pass++) {
            int x0 = pass * (dx / 2), y0 = pass * (dy / 2);
            if (pass == 1 && x0 == 0 && y0 == 0) break;
            for (int y = y0; y < h; y += dy) {
                b.getPixels(row, 0, w, 0, y, w, 1);
                for (int x = x0; x < w; x += dx) {
                    if (visible(row[x])) return false;
                }
            }
        }
        return true;
    }

    public static int capacity(Bitmap b) {
        return Math.min(131072, Math.max(4096, b.getWidth() * b.getHeight() / 12));
    }
}
