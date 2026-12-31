package com.limelight;

import android.app.Activity;
import android.content.Context;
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
import android.widget.ScrollView;
import android.widget.TextView;

public final class TsumigeMenu {
    public interface Host {
        void onMenuClosed();
        void onShowKeyboard();
        boolean isTouchpadOn();
        boolean isPanZoomOn();
        void onSetTouchpad(boolean on);
        void onSetPanZoom(boolean on);
        void onDisconnect();
        void onConfirmQuit();
    }

    private final Context context;
    private final TsumigeTheme theme;
    private final Host host;
    private final FrameLayout root;
    private final FrameLayout panel;
    private final LinearLayout rows;
    private final View quitOverlay;
    private Button quitButton;
    private ProgressBar quitSpinner;
    private TextView quitFail;
    private Row panZoomRow;
    private Row touchpadRow;

    private static final class Row {
        final LinearLayout view;
        final TextView title;
        final View toggle;
        final View track;
        final View thumb;
        boolean on;
        Row(LinearLayout view, TextView title, View toggle, View track, View thumb) {
            this.view = view;
            this.title = title;
            this.toggle = toggle;
            this.track = track;
            this.thumb = thumb;
        }
    }

    public TsumigeMenu(Activity activity, TsumigeTheme theme, String title, Host host) {
        this.context = activity;
        this.theme = theme;
        this.host = host;

        root = new FrameLayout(context);
        root.setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        root.setVisibility(View.GONE);

        View dim = new View(context);
        dim.setLayoutParams(new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        dim.setBackgroundColor(0x80000000);
        dim.setClickable(true);
        dim.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                host.onMenuClosed();
            }
        });
        root.addView(dim);

        panel = new FrameLayout(context);
        FrameLayout.LayoutParams panelParams = new FrameLayout.LayoutParams(
                TsumigeTheme.dp(context, 336), ViewGroup.LayoutParams.MATCH_PARENT,
                Gravity.END);
        panel.setLayoutParams(panelParams);
        panel.setBackgroundColor(theme.surface);
        View edge = new View(context);
        FrameLayout.LayoutParams edgeParams = new FrameLayout.LayoutParams(
                TsumigeTheme.dp(context, 1), ViewGroup.LayoutParams.MATCH_PARENT,
                Gravity.START);
        edge.setLayoutParams(edgeParams);
        edge.setBackgroundColor(theme.border);
        panel.addView(edge);

        ScrollView scroll = new ScrollView(context);
        scroll.setLayoutParams(new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        scroll.setClipToPadding(false);
        rows = new LinearLayout(context);
        rows.setOrientation(LinearLayout.VERTICAL);
        int pad = TsumigeTheme.dp(context, 12);
        rows.setPadding(pad, pad, pad, pad);
        scroll.addView(rows, new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        panel.addView(scroll);
        root.addView(panel);

        LinearLayout head = new LinearLayout(context);
        head.setOrientation(LinearLayout.HORIZONTAL);
        head.setGravity(Gravity.CENTER_VERTICAL);
        TextView name = TsumigeTheme.label(context, theme, title, 15, true, theme.text);
        LinearLayout.LayoutParams nameParams = new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1);
        nameParams.setMarginStart(TsumigeTheme.dp(context, 10));
        name.setLayoutParams(nameParams);
        name.setSingleLine(true);
        name.setEllipsize(android.text.TextUtils.TruncateAt.END);
        head.addView(name);
        ImageView close = new ImageView(context);
        LinearLayout.LayoutParams closeParams = new LinearLayout.LayoutParams(
                TsumigeTheme.dp(context, 48), TsumigeTheme.dp(context, 48));
        close.setLayoutParams(closeParams);
        close.setScaleType(ImageView.ScaleType.CENTER);
        close.setImageResource(R.drawable.tsumige_close);
        close.setColorFilter(theme.text, PorterDuff.Mode.SRC_IN);
        close.setContentDescription("Close menu");
        close.setClickable(true);
        close.setFocusable(true);
        close.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                host.onMenuClosed();
            }
        });
        head.addView(close);
        rows.addView(head);

        addRow(R.drawable.tsumige_keyboard, theme.accent, theme.text, "Show keyboard", null,
                false, "Show keyboard", new Runnable() {
                    @Override
                    public void run() {
                        host.onShowKeyboard();
                    }
                });
        panZoomRow = addRow(R.drawable.tsumige_zoom, theme.accent, theme.text, "Pan and zoom",
                "Pinch to zoom, drag to move", true, "Pan and zoom",
                new Runnable() {
                    @Override
                    public void run() {
                        host.onSetPanZoom(!host.isPanZoomOn());
                        syncSwitches();
                    }
                });
        touchpadRow = addRow(R.drawable.tsumige_touchpad, theme.accent, theme.text, "Touchpad",
                "Drag to move the pointer", true, "Touchpad",
                new Runnable() {
                    @Override
                    public void run() {
                        host.onSetTouchpad(!host.isTouchpadOn());
                        syncSwitches();
                    }
                });

        View divider = new View(context);
        LinearLayout.LayoutParams dividerParams = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, TsumigeTheme.dp(context, 1));
        dividerParams.setMargins(TsumigeTheme.dp(context, 12),
                TsumigeTheme.dp(context, 8),
                TsumigeTheme.dp(context, 12), TsumigeTheme.dp(context, 8));
        divider.setLayoutParams(dividerParams);
        divider.setBackgroundColor(theme.border);
        rows.addView(divider);

        addRow(R.drawable.tsumige_disconnect, theme.accent, theme.text, "Disconnect",
                "The game keeps running", false, "Disconnect", new Runnable() {
                    @Override
                    public void run() {
                        host.onDisconnect();
                    }
                });
        addRow(R.drawable.tsumige_quit, theme.danger, theme.danger, "Quit game", null,
                false, "Quit game", new Runnable() {
                    @Override
                    public void run() {
                        showQuit();
                    }
                });

        quitOverlay = buildQuitDialog();
        quitOverlay.setVisibility(View.GONE);
        root.addView(quitOverlay);

        root.setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override
            public android.view.WindowInsets onApplyWindowInsets(View v,
                    android.view.WindowInsets insets) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
                        && insets.getDisplayCutout() != null) {
                    android.view.DisplayCutout cutout = insets.getDisplayCutout();
                    panel.setPadding(0, cutout.getSafeInsetTop(),
                            cutout.getSafeInsetRight(), cutout.getSafeInsetBottom());
                    FrameLayout.LayoutParams panelParams =
                            (FrameLayout.LayoutParams) panel.getLayoutParams();
                    panelParams.width = TsumigeTheme.dp(context, 336)
                            + cutout.getSafeInsetRight();
                    panel.setLayoutParams(panelParams);
                    quitOverlay.setPadding(cutout.getSafeInsetLeft(), cutout.getSafeInsetTop(),
                            cutout.getSafeInsetRight(), cutout.getSafeInsetBottom());
                }
                return insets;
            }
        });
        syncSwitches();
    }

    public View root() {
        return root;
    }

    public boolean isShowing() {
        return root.getVisibility() == View.VISIBLE;
    }

    public boolean isQuitShowing() {
        return quitOverlay.getVisibility() == View.VISIBLE;
    }

    public void show() {
        syncSwitches();
        panel.setVisibility(View.VISIBLE);
        quitOverlay.setVisibility(View.GONE);
        root.setVisibility(View.VISIBLE);
    }

    public void hide() {
        root.setVisibility(View.GONE);
        quitOverlay.setVisibility(View.GONE);
        panel.setVisibility(View.VISIBLE);
    }

    public void hideQuit() {
        quitOverlay.setVisibility(View.GONE);
        panel.setVisibility(View.VISIBLE);
    }

    public void setQuitBusy(boolean busy) {
        quitButton.setEnabled(!busy);
        quitButton.setAlpha(busy ? 0.4f : 1.0f);
        quitSpinner.setVisibility(busy ? View.VISIBLE : View.GONE);
        if (busy) {
            quitFail.setVisibility(View.GONE);
        }
    }

    public void setQuitFailed(String message) {
        setQuitBusy(false);
        quitFail.setText(message);
        quitFail.setVisibility(View.VISIBLE);
    }

    public void syncSwitches() {
        setRowOn(panZoomRow, host.isPanZoomOn(), "Pan and zoom");
        setRowOn(touchpadRow, host.isTouchpadOn(), "Touchpad");
    }

    private Row addRow(int icon, int iconColor, int titleColor, String title, final String sub,
            boolean toggle, String description, final Runnable onTap) {
        LinearLayout row = new LinearLayout(context);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinimumHeight(TsumigeTheme.dp(context, sub != null ? 58 : 54));
        int hPad = TsumigeTheme.dp(context, 12);
        row.setPadding(hPad, 0, hPad, 0);
        row.setClickable(true);
        row.setFocusable(true);
        TypedValue ripple = new TypedValue();
        if (context.getTheme().resolveAttribute(
                android.R.attr.selectableItemBackground, ripple, true)) {
            row.setBackgroundResource(ripple.resourceId);
        }
        ImageView image = new ImageView(context);
        LinearLayout.LayoutParams iconParams = new LinearLayout.LayoutParams(
                TsumigeTheme.dp(context, 22), TsumigeTheme.dp(context, 22));
        iconParams.setMarginEnd(TsumigeTheme.dp(context, 16));
        image.setLayoutParams(iconParams);
        image.setImageResource(icon);
        image.setColorFilter(iconColor, PorterDuff.Mode.SRC_IN);
        row.addView(image);
        LinearLayout texts = new LinearLayout(context);
        texts.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams textsParams = new LinearLayout.LayoutParams(
                0, ViewGroup.LayoutParams.WRAP_CONTENT, 1);
        texts.setLayoutParams(textsParams);
        TextView titleView = TsumigeTheme.label(context, theme, title, 15, false, titleColor);
        texts.addView(titleView);
        if (sub != null) {
            TextView subView = TsumigeTheme.label(context, theme, sub, 12.5f, false, theme.mutedText);
            texts.addView(subView);
        }
        row.addView(texts);
        View toggleView = null;
        View track = null;
        View thumb = null;
        if (toggle) {
            FrameLayout box = new FrameLayout(context);
            FrameLayout.LayoutParams boxParams = new FrameLayout.LayoutParams(
                    TsumigeTheme.dp(context, 46), TsumigeTheme.dp(context, 26));
            box.setLayoutParams(boxParams);
            track = new View(context);
            track.setLayoutParams(new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT));
            box.addView(track);
            thumb = new View(context);
            box.addView(thumb);
            toggleView = box;
            row.addView(box);
        }
        final Row holder = new Row(row, titleView, toggleView, track, thumb);
        row.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                onTap.run();
            }
        });
        rows.addView(row);
        return holder;
    }

    private void setRowOn(Row row, boolean on, String name) {
        if (row == null || row.toggle == null) {
            return;
        }
        row.on = on;
        GradientDrawable trackBg = new GradientDrawable();
        trackBg.setCornerRadius(TsumigeTheme.dp(context, 13));
        if (on) {
            trackBg.setColor(TsumigeTheme.withAlpha(theme.accent, 0.45f));
        } else {
            trackBg.setColor(TsumigeTheme.withAlpha(theme.mutedText, 0.25f));
            trackBg.setStroke(
                    TsumigeTheme.dp(context, 2), theme.mutedText);
        }
        row.track.setBackground(trackBg);
        GradientDrawable thumbBg = new GradientDrawable();
        thumbBg.setShape(GradientDrawable.OVAL);
        thumbBg.setColor(on ? theme.accent : theme.mutedText);
        int size = TsumigeTheme.dp(context, on ? 20 : 14);
        FrameLayout.LayoutParams thumbParams = new FrameLayout.LayoutParams(size, size);
        if (on) {
            thumbParams.gravity = Gravity.END | Gravity.CENTER_VERTICAL;
            thumbParams.setMarginEnd(TsumigeTheme.dp(context, 1));
        } else {
            thumbParams.gravity = Gravity.START | Gravity.CENTER_VERTICAL;
            thumbParams.setMarginStart(TsumigeTheme.dp(context, 4));
        }
        row.thumb.setLayoutParams(thumbParams);
        row.thumb.setBackground(thumbBg);
        row.view.setContentDescription(name + (on ? ", on" : ", off"));
    }

    private View buildQuitDialog() {
        FrameLayout overlay = new FrameLayout(context);
        overlay.setLayoutParams(new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        View tapCatcher = new View(context);
        tapCatcher.setLayoutParams(new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        tapCatcher.setClickable(true);
        tapCatcher.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                hideQuit();
            }
        });
        overlay.addView(tapCatcher);
        LinearLayout card = new LinearLayout(context);
        card.setOrientation(LinearLayout.VERTICAL);
        FrameLayout.LayoutParams cardParams = new FrameLayout.LayoutParams(
                TsumigeTheme.dp(context, 430), ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER);
        card.setLayoutParams(cardParams);
        GradientDrawable cardBg = new GradientDrawable();
        cardBg.setCornerRadius(TsumigeTheme.dp(context, 16));
        cardBg.setColor(theme.surface);
        cardBg.setStroke(TsumigeTheme.dp(context, 1), theme.border);
        card.setBackground(cardBg);
        int pad = TsumigeTheme.dp(context, 24);
        card.setPadding(pad, pad, pad, pad);
        TextView title = TsumigeTheme.label(context, theme, "Quit game", 20, true, theme.text);
        card.addView(title);
        TextView message = TsumigeTheme.label(context, theme,
                "Are you sure you want to quit the running game? "
                        + "All unsaved data will be lost.",
                15, false, theme.mutedText);
        LinearLayout.LayoutParams messageParams = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        messageParams.topMargin = TsumigeTheme.dp(context, 10);
        messageParams.bottomMargin = TsumigeTheme.dp(context, 22);
        message.setLayoutParams(messageParams);
        message.setLineSpacing(0, 1.5f);
        card.addView(message);
        quitFail = TsumigeTheme.label(context, theme, "", 14, false, theme.danger);
        LinearLayout.LayoutParams failParams = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        failParams.bottomMargin = TsumigeTheme.dp(context, 12);
        quitFail.setLayoutParams(failParams);
        quitFail.setVisibility(View.GONE);
        card.addView(quitFail);
        LinearLayout buttons = new LinearLayout(context);
        buttons.setOrientation(LinearLayout.HORIZONTAL);
        buttons.setGravity(Gravity.CENTER_VERTICAL);
        Button cancel = TsumigeConnecting.glassButton(context, theme, "Cancel");
        LinearLayout.LayoutParams cancelParams = new LinearLayout.LayoutParams(
                0, TsumigeTheme.dp(context, 48), 1);
        cancelParams.setMarginEnd(TsumigeTheme.dp(context, 12));
        cancel.setLayoutParams(cancelParams);
        cancel.setContentDescription("Cancel");
        cancel.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                hideQuit();
            }
        });
        buttons.addView(cancel);
        quitButton = new Button(context);
        quitButton.setText("Quit game");
        quitButton.setAllCaps(false);
        quitButton.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        quitButton.setTextColor(theme.onDanger);
        if (theme.semibold != null) {
            quitButton.setTypeface(theme.semibold);
        }
        GradientDrawable quitBg = new GradientDrawable();
        quitBg.setCornerRadius(TsumigeTheme.dp(context, 14));
        quitBg.setColor(theme.danger);
        quitButton.setBackground(quitBg);
        quitButton.setStateListAnimator(null);
        LinearLayout.LayoutParams quitParams = new LinearLayout.LayoutParams(
                0, TsumigeTheme.dp(context, 48), 1);
        quitButton.setLayoutParams(quitParams);
        quitButton.setContentDescription("Quit game");
        quitButton.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                setQuitBusy(true);
                host.onConfirmQuit();
            }
        });
        buttons.addView(quitButton);
        quitSpinner = new ProgressBar(context);
        LinearLayout.LayoutParams spinnerParams = new LinearLayout.LayoutParams(
                TsumigeTheme.dp(context, 24), TsumigeTheme.dp(context, 24));
        spinnerParams.setMarginStart(TsumigeTheme.dp(context, 12));
        quitSpinner.setLayoutParams(spinnerParams);
        quitSpinner.getIndeterminateDrawable()
                .setColorFilter(theme.danger, PorterDuff.Mode.SRC_IN);
        quitSpinner.setVisibility(View.GONE);
        buttons.addView(quitSpinner);
        card.addView(buttons);
        overlay.addView(card);
        return overlay;
    }

    private void showQuit() {
        setQuitBusy(false);
        quitFail.setVisibility(View.GONE);
        panel.setVisibility(View.GONE);
        quitOverlay.setVisibility(View.VISIBLE);
    }
}
