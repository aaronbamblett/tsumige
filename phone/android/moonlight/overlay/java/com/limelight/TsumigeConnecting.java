package com.limelight;

import android.app.Activity;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.PorterDuff;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;

// The connecting screen: blurred art, cover, title, spinner, Cancel, and
// the back hint at the bottom. The status line stays on Connecting to
// <PC> while later stage texts go to the listener only.
public final class TsumigeConnecting {
    private TsumigeConnecting() {}

    public static Button glassButton(Context context, TsumigeTheme theme, String label) {
        Button button = new Button(context);
        button.setText(label);
        button.setAllCaps(false);
        button.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        button.setTextColor(theme.accent);
        if (theme.semibold != null) {
            button.setTypeface(theme.semibold);
        }
        GradientDrawable bg = new GradientDrawable();
        bg.setCornerRadius(TsumigeTheme.dp(context, 14));
        bg.setColor(0x0DF3EEFB);
        bg.setStroke(TsumigeTheme.dp(context, 1), theme.border);
        button.setBackground(bg);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            button.setStateListAnimator(null);
        }
        button.setMinHeight(TsumigeTheme.dp(context, 48));
        button.setMinimumWidth(TsumigeTheme.dp(context, 150));
        return button;
    }

    private static TextView label(Context context, TsumigeTheme theme, String text,
            float sp, boolean strong, int color) {
        TextView view = new TextView(context);
        view.setText(text);
        view.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        view.setTextColor(color);
        if (strong && theme.semibold != null) {
            view.setTypeface(theme.semibold);
        } else if (!strong && theme.regular != null) {
            view.setTypeface(theme.regular);
        }
        return view;
    }

    public static View build(Activity activity, TsumigeTheme theme,
            String title, String pcName, final Runnable onCancel) {
        Context context = activity;
        FrameLayout root = new FrameLayout(context);
        root.setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        root.setBackgroundColor(0xFF000000);

        Bitmap art = TsumigeTheme.decodeBounded(
                theme.backgroundPath != null ? theme.backgroundPath : theme.coverPath, 1024);
        if (art != null) {
            ImageView bg = new ImageView(context);
            bg.setLayoutParams(new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
            bg.setScaleType(ImageView.ScaleType.CENTER_CROP);
            bg.setImageBitmap(art);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                bg.setRenderEffect(android.graphics.RenderEffect.createBlurEffect(
                        22, 22, android.graphics.Shader.TileMode.CLAMP));
            }
            root.addView(bg);
            View scrim = new View(context);
            scrim.setLayoutParams(new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
            scrim.setBackgroundColor(0x9E000000);
            root.addView(scrim);
        }

        LinearLayout center = new LinearLayout(context);
        center.setOrientation(LinearLayout.HORIZONTAL);
        center.setGravity(Gravity.CENTER);
        FrameLayout.LayoutParams centerParams = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER);
        Bitmap cover = TsumigeTheme.decodeBounded(theme.coverPath, 512);
        if (cover != null) {
            ImageView coverView = new ImageView(context);
            LinearLayout.LayoutParams coverParams = new LinearLayout.LayoutParams(
                    TsumigeTheme.dp(context, 172), TsumigeTheme.dp(context, 258));
            coverParams.setMarginEnd(TsumigeTheme.dp(context, 34));
            coverView.setLayoutParams(coverParams);
            coverView.setScaleType(ImageView.ScaleType.CENTER_CROP);
            coverView.setImageBitmap(cover);
            GradientDrawable rounded = new GradientDrawable();
            rounded.setCornerRadius(TsumigeTheme.dp(context, 12));
            rounded.setColor(0xFF000000);
            coverView.setBackground(rounded);
            coverView.setClipToOutline(true);
            center.addView(coverView);
        }

        LinearLayout texts = new LinearLayout(context);
        texts.setOrientation(LinearLayout.VERTICAL);
        texts.setGravity(Gravity.START);
        TextView titleView = label(context, theme, title, 24, true, theme.text);
        titleView.setMaxWidth(TsumigeTheme.dp(context, 360));
        texts.addView(titleView);

        LinearLayout status = new LinearLayout(context);
        status.setOrientation(LinearLayout.HORIZONTAL);
        status.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams statusParams = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        statusParams.topMargin = TsumigeTheme.dp(context, 16);
        statusParams.bottomMargin = TsumigeTheme.dp(context, 26);
        status.setLayoutParams(statusParams);
        ProgressBar spinner = new ProgressBar(context);
        LinearLayout.LayoutParams spinnerParams = new LinearLayout.LayoutParams(
                TsumigeTheme.dp(context, 18), TsumigeTheme.dp(context, 18));
        spinnerParams.setMarginEnd(TsumigeTheme.dp(context, 11));
        spinner.setLayoutParams(spinnerParams);
        spinner.getIndeterminateDrawable().setColorFilter(theme.accent, PorterDuff.Mode.SRC_IN);
        spinner.setContentDescription(null);
        status.addView(spinner);
        status.addView(label(context, theme, "Connecting to " + pcName + "…", 15, false, 0xFFD9D1EA));
        texts.addView(status);

        Button cancel = glassButton(context, theme, "Cancel");
        cancel.setContentDescription("Cancel");
        cancel.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                onCancel.run();
            }
        });
        texts.addView(cancel);
        center.addView(texts);
        root.addView(center, centerParams);

        LinearLayout hint = new LinearLayout(context);
        hint.setOrientation(LinearLayout.HORIZONTAL);
        hint.setGravity(Gravity.CENTER);
        FrameLayout.LayoutParams hintParams = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM);
        hintParams.bottomMargin = TsumigeTheme.dp(context, 22);
        ImageView backIcon = new ImageView(context);
        backIcon.setImageResource(R.drawable.tsumige_back);
        backIcon.setColorFilter(theme.accent, PorterDuff.Mode.SRC_IN);
        LinearLayout.LayoutParams iconParams = new LinearLayout.LayoutParams(
                TsumigeTheme.dp(context, 18), TsumigeTheme.dp(context, 18));
        iconParams.setMarginEnd(TsumigeTheme.dp(context, 8));
        backIcon.setLayoutParams(iconParams);
        hint.addView(backIcon);
        hint.addView(label(context, theme,
                "Go back to bring up the menu. The game keeps running.", 13.5f, false, 0xFFD9D1EA));
        root.addView(hint, hintParams);

        root.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override
            public android.view.WindowInsets onApplyWindowInsets(View v,
                    android.view.WindowInsets insets) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
                        && insets.getDisplayCutout() != null) {
                    android.view.DisplayCutout cutout = insets.getDisplayCutout();
                    v.setPadding(cutout.getSafeInsetLeft(), cutout.getSafeInsetTop(),
                            cutout.getSafeInsetRight(), cutout.getSafeInsetBottom());
                }
                return insets;
            }
        });
        return root;
    }
}
