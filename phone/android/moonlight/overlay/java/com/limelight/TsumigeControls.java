package com.limelight;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.view.Gravity;
import android.view.HapticFeedbackConstants;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.limelight.nvstream.input.ControllerPacket;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

public final class TsumigeControls extends FrameLayout {
    public interface Output {
        void onPad(int buttonFlags, byte leftTrigger, byte rightTrigger);
        void onKey(int androidKeyCode, boolean down);
    }

    private interface OnHold {
        void onHold(boolean held);
    }

    private final TsumigeTheme theme;
    private final Output output;
    private int discrete;
    private int dpad;
    private boolean ltHeld;
    private boolean rtHeld;
    private int lastFlags;
    private byte lastLt;
    private byte lastRt;
    private final List<HoldButton> holdButtons = new ArrayList<HoldButton>();
    private DpadView dpadView;
    private LinearLayout keyColumn;
    private boolean keysLeft;
    private final View gameLayer;

    public TsumigeControls(Context context, TsumigeTheme theme, Output output,
            View.OnTouchListener gameTouch) {
        super(context);
        this.theme = theme;
        this.output = output;
        gameLayer = new View(context);
        gameLayer.setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        gameLayer.setFocusable(false);
        gameLayer.setClickable(false);
        gameLayer.setOnTouchListener(gameTouch);
        setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        setClickable(false);
        setFocusable(false);
        setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
            @Override
            public android.view.WindowInsets onApplyWindowInsets(View v,
                    android.view.WindowInsets insets) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
                        && insets.getDisplayCutout() != null) {
                    android.view.DisplayCutout cutout = insets.getDisplayCutout();
                    keysLeft = cutout.getSafeInsetRight() > 0
                            && cutout.getSafeInsetLeft() == 0;
                    layoutKeyColumn();
                }
                return insets;
            }
        });
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        return false;
    }

    public void showPad() {
        release();
        removeAllViews();
        addView(gameLayer);
        holdButtons.clear();
        keyColumn = null;
        addTrigger("LT", Gravity.TOP | Gravity.START, 12, 12, 0, 0, true);
        addFlagButton("LB", 60, 38, Gravity.TOP | Gravity.START, 12, 58, 0, 0,
                14, 15, ControllerPacket.LB_FLAG);
        dpadView = new DpadView(getContext());
        FrameLayout.LayoutParams dpadParams = new FrameLayout.LayoutParams(
                TsumigeTheme.dp(getContext(), 138), TsumigeTheme.dp(getContext(), 138),
                Gravity.BOTTOM | Gravity.START);
        dpadParams.setMargins(TsumigeTheme.dp(getContext(), 12), 0, 0,
                TsumigeTheme.dp(getContext(), 60));
        dpadView.setLayoutParams(dpadParams);
        addView(dpadView);
        addFlagButton("Back", 60, 36, Gravity.BOTTOM | Gravity.START, 12, 0, 0, 14,
                18, 12.5f, ControllerPacket.BACK_FLAG);
        addTrigger("RT", Gravity.TOP | Gravity.END, 0, 12, 12, 0, false);
        addFlagButton("RB", 60, 38, Gravity.TOP | Gravity.END, 0, 58, 12, 0,
                14, 15, ControllerPacket.RB_FLAG);
        FrameLayout box = new FrameLayout(getContext());
        FrameLayout.LayoutParams boxParams = new FrameLayout.LayoutParams(
                TsumigeTheme.dp(getContext(), 138), TsumigeTheme.dp(getContext(), 138),
                Gravity.BOTTOM | Gravity.END);
        boxParams.setMargins(0, 0, TsumigeTheme.dp(getContext(), 12),
                TsumigeTheme.dp(getContext(), 60));
        box.setLayoutParams(boxParams);
        box.setClickable(false);
        box.setFocusable(false);
        addView(box);
        addFaceButton(box, "Y", ControllerPacket.Y_FLAG,
                Gravity.TOP | Gravity.CENTER_HORIZONTAL);
        addFaceButton(box, "A", ControllerPacket.A_FLAG,
                Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        addFaceButton(box, "X", ControllerPacket.X_FLAG,
                Gravity.START | Gravity.CENTER_VERTICAL);
        addFaceButton(box, "B", ControllerPacket.B_FLAG,
                Gravity.END | Gravity.CENTER_VERTICAL);
        addFlagButton("Start", 60, 36, Gravity.BOTTOM | Gravity.END, 0, 0, 12, 14,
                18, 12.5f, ControllerPacket.PLAY_FLAG);
    }

    public void showKeys(String[] labels, int[] androidKeyCodes) {
        release();
        removeAllViews();
        addView(gameLayer);
        holdButtons.clear();
        dpadView = null;
        LinearLayout column = new LinearLayout(getContext());
        column.setOrientation(LinearLayout.VERTICAL);
        keyColumn = column;
        layoutKeyColumn();
        for (int i = 0; i < labels.length; i++) {
            final int keyCode = androidKeyCodes[i];
            HoldButton button = new HoldButton(getContext(), labels[i], 14,
                    labels[i].length() > 5 ? 12.5f : 15, false, new OnHold() {
                        @Override
                        public void onHold(boolean held) {
                            output.onKey(keyCode, held);
                        }
                    });
            LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(
                    TsumigeTheme.dp(getContext(), 60), TsumigeTheme.dp(getContext(), 50));
            if (i > 0) {
                params.topMargin = TsumigeTheme.dp(getContext(), 8);
            }
            button.setLayoutParams(params);
            column.addView(button);
            holdButtons.add(button);
        }
        addView(column);
    }

    public void showNothing() {
        release();
        removeAllViews();
        holdButtons.clear();
        dpadView = null;
        keyColumn = null;
    }

    public void release() {
        boolean padHeld = discrete != 0 || dpad != 0 || ltHeld || rtHeld;
        discrete = 0;
        dpad = 0;
        ltHeld = false;
        rtHeld = false;
        if (padHeld) {
            emitPad();
        }
        for (HoldButton button : holdButtons) {
            button.release();
        }
        if (dpadView != null) {
            dpadView.release();
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        release();
        super.onDetachedFromWindow();
    }

    public static int dpadFlags(float x, float y, float size) {
        float dx = x - size / 2;
        float dy = y - size / 2;
        if (Math.hypot(dx, dy) < size * 0.12f) {
            return 0;
        }
        int flags = 0;
        float ax = Math.abs(dx);
        float ay = Math.abs(dy);
        if (ax > ay * 2.414f) {
            flags |= dx > 0 ? ControllerPacket.RIGHT_FLAG : ControllerPacket.LEFT_FLAG;
        } else if (ay > ax * 2.414f) {
            flags |= dy > 0 ? ControllerPacket.DOWN_FLAG : ControllerPacket.UP_FLAG;
        } else {
            flags |= dx > 0 ? ControllerPacket.RIGHT_FLAG : ControllerPacket.LEFT_FLAG;
            flags |= dy > 0 ? ControllerPacket.DOWN_FLAG : ControllerPacket.UP_FLAG;
        }
        return flags;
    }

    private void emitPad() {
        int flags = discrete | dpad;
        byte lt = ltHeld ? (byte) 0xFF : 0;
        byte rt = rtHeld ? (byte) 0xFF : 0;
        if (flags == lastFlags && lt == lastLt && rt == lastRt) {
            return;
        }
        lastFlags = flags;
        lastLt = lt;
        lastRt = rt;
        output.onPad(flags, lt, rt);
    }

    private void layoutKeyColumn() {
        if (keyColumn == null) {
            return;
        }
        FrameLayout.LayoutParams params = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                keysLeft ? Gravity.START | Gravity.CENTER_VERTICAL
                        : Gravity.END | Gravity.CENTER_VERTICAL);
        int margin = TsumigeTheme.dp(getContext(), 12);
        if (keysLeft) {
            params.setMargins(margin, 0, 0, 0);
        } else {
            params.setMargins(0, 0, margin, 0);
        }
        keyColumn.setLayoutParams(params);
    }

    private void placeButton(TextView view, int widthDp, int heightDp, int gravity,
            int startDp, int topDp, int endDp, int bottomDp) {
        FrameLayout.LayoutParams params = new FrameLayout.LayoutParams(
                TsumigeTheme.dp(getContext(), widthDp), TsumigeTheme.dp(getContext(), heightDp),
                gravity);
        params.setMargins(TsumigeTheme.dp(getContext(), startDp),
                TsumigeTheme.dp(getContext(), topDp), TsumigeTheme.dp(getContext(), endDp),
                TsumigeTheme.dp(getContext(), bottomDp));
        view.setLayoutParams(params);
    }

    private void addFlagButton(String label, int widthDp, int heightDp, int gravity,
            int startDp, int topDp, int endDp, int bottomDp, int radiusDp, float textSp,
            final int flag) {
        HoldButton view = new HoldButton(getContext(), label, radiusDp, textSp, false,
                new OnHold() {
                    @Override
                    public void onHold(boolean held) {
                        if (held) {
                            discrete |= flag;
                        } else {
                            discrete &= ~flag;
                        }
                        emitPad();
                    }
                });
        placeButton(view, widthDp, heightDp, gravity, startDp, topDp, endDp, bottomDp);
        holdButtons.add(view);
        addView(view);
    }

    private void addTrigger(String label, int gravity, int startDp, int topDp, int endDp,
            int bottomDp, final boolean left) {
        HoldButton view = new HoldButton(getContext(), label, 14, 15, false, new OnHold() {
            @Override
            public void onHold(boolean held) {
                if (left) {
                    ltHeld = held;
                } else {
                    rtHeld = held;
                }
                emitPad();
            }
        });
        placeButton(view, 60, 38, gravity, startDp, topDp, endDp, bottomDp);
        holdButtons.add(view);
        addView(view);
    }

    private void addFaceButton(FrameLayout box, String label, final int flag, int gravity) {
        HoldButton view = new HoldButton(getContext(), label, 0, 17, true, new OnHold() {
            @Override
            public void onHold(boolean held) {
                if (held) {
                    discrete |= flag;
                } else {
                    discrete &= ~flag;
                }
                emitPad();
            }
        });
        FrameLayout.LayoutParams params = new FrameLayout.LayoutParams(
                TsumigeTheme.dp(getContext(), 46), TsumigeTheme.dp(getContext(), 46), gravity);
        view.setLayoutParams(params);
        holdButtons.add(view);
        box.addView(view);
    }

    private final class HoldButton extends TextView {
        private final int radiusDp;
        private final boolean oval;
        private final OnHold onHold;
        private boolean held;

        HoldButton(Context context, String label, int radiusDp, float textSp, boolean oval,
                OnHold onHold) {
            super(context);
            this.radiusDp = radiusDp;
            this.oval = oval;
            this.onHold = onHold;
            setText(label);
            setTextSize(android.util.TypedValue.COMPLEX_UNIT_SP, textSp);
            setTextColor(theme.text);
            if (theme.semibold != null) {
                setTypeface(theme.semibold);
            }
            setGravity(Gravity.CENTER);
            setContentDescription(label);
            setClickable(true);
            setFocusable(false);
            paint(false);
        }

        @Override
        public boolean onTouchEvent(MotionEvent event) {
            int action = event.getActionMasked();
            if (action == MotionEvent.ACTION_DOWN) {
                if (!held) {
                    held = true;
                    performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP);
                    paint(true);
                    onHold.onHold(true);
                }
                return true;
            }
            if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
                if (held) {
                    held = false;
                    paint(false);
                    onHold.onHold(false);
                }
                return true;
            }
            return false;
        }

        void release() {
            if (held) {
                held = false;
                paint(false);
                onHold.onHold(false);
            }
        }

        private void paint(boolean pressed) {
            GradientDrawable bg = new GradientDrawable();
            if (oval) {
                bg.setShape(GradientDrawable.OVAL);
            } else {
                bg.setCornerRadius(TsumigeTheme.dp(getContext(), radiusDp));
            }
            if (pressed) {
                bg.setColor(TsumigeTheme.withAlpha(theme.accent, 0.45f));
            } else {
                bg.setColor(TsumigeTheme.withAlpha(theme.surface, 0.55f));
            }
            bg.setStroke(TsumigeTheme.dp(getContext(), 1),
                    TsumigeTheme.withAlpha(theme.text, 0.28f));
            setBackground(bg);
        }
    }

    private final class DpadView extends View {
        private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint stroke = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Paint chevron = new Paint(Paint.ANTI_ALIAS_FLAG);
        private Path cross;
        private boolean active;

        DpadView(Context context) {
            super(context);
            setClickable(true);
            setFocusable(false);
            setContentDescription("D-pad");
            chevron.setStyle(Paint.Style.STROKE);
            chevron.setStrokeWidth(TsumigeTheme.dp(context, 2));
            chevron.setStrokeCap(Paint.Cap.ROUND);
            chevron.setStrokeJoin(Paint.Join.ROUND);
        }

        @Override
        protected void onSizeChanged(int w, int h, int oldW, int oldH) {
            super.onSizeChanged(w, h, oldW, oldH);
            updateExclusion();
            int size = Math.min(w, h);
            if (size <= 0) {
                cross = null;
                return;
            }
            float arm = size / 3f;
            float middle = (size - arm) / 2;
            float radius = TsumigeTheme.dp(getContext(), 12);
            float half = TsumigeTheme.dp(getContext(), 1) / 2f;
            Path vertical = new Path();
            vertical.addRoundRect(new RectF(middle, half, middle + arm, size - half),
                    radius, radius, Path.Direction.CW);
            Path horizontal = new Path();
            horizontal.addRoundRect(new RectF(half, middle, size - half, middle + arm),
                    radius, radius, Path.Direction.CW);
            cross = new Path();
            cross.op(vertical, horizontal, Path.Op.UNION);
        }

        @Override
        protected void onAttachedToWindow() {
            super.onAttachedToWindow();
            updateExclusion();
        }

        private void updateExclusion() {
            if (Build.VERSION.SDK_INT >= 29 && getWidth() > 0 && getHeight() > 0) {
                setSystemGestureExclusionRects(
                        Collections.singletonList(new Rect(0, 0, getWidth(), getHeight())));
            }
        }

        @Override
        public boolean onTouchEvent(MotionEvent event) {
            int action = event.getActionMasked();
            if (action == MotionEvent.ACTION_DOWN) {
                active = true;
                pressAt(event.getX(), event.getY());
                return true;
            }
            if (action == MotionEvent.ACTION_MOVE) {
                if (active) {
                    pressAt(event.getX(), event.getY());
                }
                return true;
            }
            if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
                active = false;
                if (dpad != 0) {
                    dpad = 0;
                    invalidate();
                    emitPad();
                }
                return true;
            }
            return false;
        }

        void release() {
            active = false;
            invalidate();
        }

        private void pressAt(float x, float y) {
            int flags = dpadFlags(x, y, Math.min(getWidth(), getHeight()));
            if (flags != dpad) {
                if (dpad == 0 && flags != 0) {
                    performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP);
                }
                dpad = flags;
                invalidate();
                emitPad();
            }
        }

        @Override
        protected void onDraw(Canvas canvas) {
            int size = Math.min(getWidth(), getHeight());
            float arm = size / 3f;
            float middle = (size - arm) / 2;
            fill.setStyle(Paint.Style.FILL);
            fill.setColor(dpad != 0 ? TsumigeTheme.withAlpha(theme.accent, 0.45f)
                    : TsumigeTheme.withAlpha(theme.surface, 0.55f));
            stroke.setStyle(Paint.Style.STROKE);
            stroke.setStrokeWidth(TsumigeTheme.dp(getContext(), 1));
            stroke.setColor(TsumigeTheme.withAlpha(theme.text, 0.28f));
            if (cross != null) {
                canvas.drawPath(cross, fill);
                canvas.drawPath(cross, stroke);
            }
            chevron.setColor(theme.text);
            float half = TsumigeTheme.dp(getContext(), 20) / 2;
            float cx = size / 2f;
            drawChevron(canvas, cx, middle / 2, half, 0);
            drawChevron(canvas, cx, size - middle / 2, half, 1);
            drawChevron(canvas, middle / 2, size / 2f, half, 2);
            drawChevron(canvas, size - middle / 2, size / 2f, half, 3);
            super.onDraw(canvas);
        }

        private void drawChevron(Canvas canvas, float cx, float cy, float half, int direction) {
            float rise = half / 2;
            Path path = new Path();
            if (direction == 0) {
                path.moveTo(cx - half / 2, cy + rise);
                path.lineTo(cx, cy - rise);
                path.lineTo(cx + half / 2, cy + rise);
            } else if (direction == 1) {
                path.moveTo(cx - half / 2, cy - rise);
                path.lineTo(cx, cy + rise);
                path.lineTo(cx + half / 2, cy - rise);
            } else if (direction == 2) {
                path.moveTo(cx + rise, cy - half / 2);
                path.lineTo(cx - rise, cy);
                path.lineTo(cx + rise, cy + half / 2);
            } else {
                path.moveTo(cx - rise, cy - half / 2);
                path.lineTo(cx + rise, cy);
                path.lineTo(cx - rise, cy + half / 2);
            }
            canvas.drawPath(path, chevron);
        }
    }
}
