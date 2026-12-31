package com.limelight;

import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Typeface;
import android.util.TypedValue;

// Look of the stream screens, from the extra `play` values. Anything the
// app omits falls back to black surfaces, white text, and the system font.
public final class TsumigeTheme {
    public static final String EXTRA_COVER_PATH = "TsumigeCoverPath";
    public static final String EXTRA_BACKGROUND_PATH = "TsumigeBackgroundPath";
    public static final String EXTRA_COLOR_SURFACE = "TsumigeColorSurface";
    public static final String EXTRA_COLOR_TEXT = "TsumigeColorText";
    public static final String EXTRA_COLOR_MUTED_TEXT = "TsumigeColorMutedText";
    public static final String EXTRA_COLOR_ACCENT = "TsumigeColorAccent";
    public static final String EXTRA_COLOR_DANGER = "TsumigeColorDanger";
    public static final String EXTRA_COLOR_BORDER = "TsumigeColorBorder";
    public static final String EXTRA_COLOR_GRADIENT_START = "TsumigeColorGradientStart";
    public static final String EXTRA_COLOR_GRADIENT_END = "TsumigeColorGradientEnd";
    public static final String EXTRA_COLOR_ON_GRADIENT = "TsumigeColorOnGradient";
    public static final String EXTRA_FONT_REGULAR = "TsumigeFontRegular";
    public static final String EXTRA_FONT_SEMIBOLD = "TsumigeFontSemibold";

    public static final int DEFAULT_SURFACE = 0xFF000000;
    public static final int DEFAULT_TEXT = 0xFFFFFFFF;
    public static final int DEFAULT_MUTED_TEXT = 0xFFFFFFFF;
    public static final int DEFAULT_ACCENT = 0xFFFFFFFF;
    public static final int DEFAULT_DANGER = 0xFFFFFFFF;
    public static final int DEFAULT_BORDER = 0xFFFFFFFF;
    public static final int DEFAULT_GRADIENT_START = 0xFF000000;
    public static final int DEFAULT_GRADIENT_END = 0xFF000000;
    public static final int DEFAULT_ON_GRADIENT = 0xFFFFFFFF;

    public final String coverPath;
    public final String backgroundPath;
    public final int surface;
    public final int text;
    public final int mutedText;
    public final int accent;
    public final int danger;
    public final int border;
    public final int gradientStart;
    public final int gradientEnd;
    public final int onGradient;
    public final Typeface regular;
    public final Typeface semibold;

    public TsumigeTheme(Context context, Intent intent) {
        coverPath = intent.getStringExtra(EXTRA_COVER_PATH);
        backgroundPath = intent.getStringExtra(EXTRA_BACKGROUND_PATH);
        surface = intent.getIntExtra(EXTRA_COLOR_SURFACE, DEFAULT_SURFACE);
        text = intent.getIntExtra(EXTRA_COLOR_TEXT, DEFAULT_TEXT);
        mutedText = intent.getIntExtra(EXTRA_COLOR_MUTED_TEXT, DEFAULT_MUTED_TEXT);
        accent = intent.getIntExtra(EXTRA_COLOR_ACCENT, DEFAULT_ACCENT);
        danger = intent.getIntExtra(EXTRA_COLOR_DANGER, DEFAULT_DANGER);
        border = intent.getIntExtra(EXTRA_COLOR_BORDER, DEFAULT_BORDER);
        gradientStart = intent.getIntExtra(EXTRA_COLOR_GRADIENT_START, DEFAULT_GRADIENT_START);
        gradientEnd = intent.getIntExtra(EXTRA_COLOR_GRADIENT_END, DEFAULT_GRADIENT_END);
        onGradient = intent.getIntExtra(EXTRA_COLOR_ON_GRADIENT, DEFAULT_ON_GRADIENT);
        regular = loadFont(context, intent.getStringExtra(EXTRA_FONT_REGULAR));
        semibold = loadFont(context, intent.getStringExtra(EXTRA_FONT_SEMIBOLD));
    }

    private static Typeface loadFont(Context context, String key) {
        if (key == null || key.isEmpty()) {
            return null;
        }
        try {
            return Typeface.createFromAsset(context.getAssets(), "flutter_assets/" + key);
        } catch (Exception e) {
            return null;
        }
    }

    public static int dp(Context context, float value) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP,
                value, context.getResources().getDisplayMetrics()));
    }

    public static Bitmap decodeBounded(String path, int maxSize) {
        if (path == null || path.isEmpty()) {
            return null;
        }
        try {
            BitmapFactory.Options bounds = new BitmapFactory.Options();
            bounds.inJustDecodeBounds = true;
            BitmapFactory.decodeFile(path, bounds);
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
                return null;
            }
            int sample = 1;
            while (bounds.outWidth / (sample * 2) >= maxSize
                    || bounds.outHeight / (sample * 2) >= maxSize) {
                sample *= 2;
            }
            BitmapFactory.Options opts = new BitmapFactory.Options();
            opts.inSampleSize = sample;
            return BitmapFactory.decodeFile(path, opts);
        } catch (Exception e) {
            return null;
        }
    }
}
