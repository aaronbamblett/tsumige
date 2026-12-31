package com.limelight;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

// Finger-touch gestures for the phone player: tap to click, hold for
// right click, drag, two-finger scroll, and pinch to zoom with pan.
// Pure logic, no Android types, so the JVM unit tests cover it directly.
// Game feeds it finger touches in screen pixels and applies the actions.
public final class TsumigeTouch {
    public static final int BUTTON_LEFT = 0x01;
    public static final int BUTTON_RIGHT = 0x03;

    public abstract static class Action {
        private Action() {}
    }

    // Absolute pointer move in stream pixels.
    public static final class Move extends Action {
        public final int x;
        public final int y;
        public Move(int x, int y) {
            this.x = x;
            this.y = y;
        }
    }

    public static final class Button extends Action {
        public final int button;
        public final boolean down;
        public Button(int button, boolean down) {
            this.button = button;
            this.down = down;
        }
    }

    // Vertical wheel amount in Moonlight high-res scroll units.
    public static final class Scroll extends Action {
        public final int amount;
        public Scroll(int amount) {
            this.amount = amount;
        }
    }

    // Stream view transform: scale around the top-left corner plus translation.
    public static final class Transform extends Action {
        public final float scale;
        public final float tx;
        public final float ty;
        public Transform(float scale, float tx, float ty) {
            this.scale = scale;
            this.tx = tx;
            this.ty = ty;
        }
    }

    // Same timing as Moonlight's absolute touch handling.
    private static final long TAP_CONFIRM_DELAY_MS = 100;
    private static final long LONG_PRESS_MS = 650;
    private static final long QUICK_TAP_UP_DELAY_MS = 100;
    private static final int LONG_PRESS_DIST_PX = 30;
    private static final int TAP_MOVE_DIST_PX = 20;
    private static final int SCROLL_SPEED = 3;
    private static final float MAX_SCALE = 4.0f;
    private static final float SNAP_SCALE = 1.05f;

    private static final int MODE_NONE = 0;
    private static final int MODE_ZOOM = 1;
    private static final int MODE_SCROLL = 2;
    private static final int MODE_PAN = 3;

    private int viewWidth;
    private int viewHeight;
    private int touchSlop;
    private boolean panZoomEnabled = true;

    private float scale = 1.0f;
    private float tx;
    private float ty;

    private final Map<Integer, float[]> pointers = new LinkedHashMap<Integer, float[]>();
    private float downX;
    private float downY;
    private float lastX;
    private float lastY;
    private boolean tapConfirmed;
    private boolean longFired;
    private int heldButton;
    private long tapDeadline = -1;
    private long longDeadline = -1;
    private long quickUpDeadline = -1;

    private int twoFingerMode = MODE_NONE;
    private boolean gestureMoved;
    private boolean noTap;
    private float startDist;
    private float startMidX;
    private float startMidY;
    private float lastDist;
    private float lastMidX;
    private float lastMidY;
    private int scrollId = -1;
    private float scrollLastY;

    public void setViewSize(int width, int height) {
        viewWidth = width;
        viewHeight = height;
    }

    public void setTouchSlop(int slop) {
        touchSlop = slop;
    }

    public boolean isPanZoomEnabled() {
        return panZoomEnabled;
    }

    public List<Action> setPanZoomEnabled(boolean enabled) {
        List<Action> out = new ArrayList<Action>();
        if (panZoomEnabled == enabled) {
            return out;
        }
        panZoomEnabled = enabled;
        // Turning it off returns to 1x.
        if (!enabled) {
            out.addAll(resetView());
        }
        if (!enabled && pointers.size() == 2) {
            twoFingerMode = MODE_SCROLL;
            scrollId = secondPointerId();
            scrollLastY = pointerY(scrollId);
        } else {
            rebaseTwoFinger();
        }
        return out;
    }

    public List<Action> resetView() {
        List<Action> out = new ArrayList<Action>();
        if (scale != 1.0f || tx != 0 || ty != 0) {
            scale = 1.0f;
            tx = 0;
            ty = 0;
            out.add(new Transform(scale, tx, ty));
        }
        rebaseTwoFinger();
        return out;
    }

    public List<Action> down(int id, float x, float y, long time) {
        List<Action> out = new ArrayList<Action>();
        if (pointers.containsKey(id) || pointers.size() >= 2) {
            return out;
        }
        pointers.put(id, new float[] { x, y });
        if (pointers.size() == 1) {
            beginPrimary(x, y, time);
        } else {
            // A second finger never leaves a button pressed on the PC.
            releaseHeld(out);
            clearDeadlines();
            if (panZoomEnabled) {
                twoFingerMode = MODE_NONE;
                gestureMoved = false;
                measureTwoFinger();
                startDist = lastDist;
                startMidX = lastMidX;
                startMidY = lastMidY;
            } else {
                twoFingerMode = MODE_SCROLL;
                scrollId = id;
                scrollLastY = y;
            }
        }
        return out;
    }

    public List<Action> move(int id, float x, float y, long time) {
        List<Action> out = new ArrayList<Action>();
        float[] pos = pointers.get(id);
        if (pos == null) {
            return out;
        }
        pos[0] = x;
        pos[1] = y;
        if (pointers.size() == 2) {
            if (panZoomEnabled) {
                moveTwoFinger(out);
            } else {
                twoFingerMode = MODE_SCROLL;
                if (scrollId < 0 || !pointers.containsKey(scrollId)) {
                    scrollId = secondPointerId();
                    scrollLastY = pointerY(scrollId);
                }
                moveScroll(id, y, out);
            }
        } else if (pointers.size() == 1) {
            movePrimary(x, y, time, out);
        }
        return out;
    }

    public List<Action> up(int id, float x, float y, long time) {
        List<Action> out = new ArrayList<Action>();
        if (!pointers.containsKey(id)) {
            return out;
        }
        boolean wasTwoFinger = pointers.size() == 2;
        pointers.remove(id);
        if (wasTwoFinger) {
            twoFingerMode = MODE_NONE;
            // The finger still down starts over as a fresh tap or pan.
            if (pointers.size() == 1) {
                Map.Entry<Integer, float[]> rest = pointers.entrySet().iterator().next();
                float[] p = rest.getValue();
                beginPrimary(p[0], p[1], time);
            }
            // Lifting pinch or scroll fingers is not a tap.
            noTap = gestureMoved;
            gestureMoved = false;
            return out;
        }
        clearDeadlines();
        if (tapConfirmed || longFired) {
            out.add(new Button(heldButton, false));
            tapConfirmed = false;
            longFired = false;
            heldButton = 0;
        } else if (noTap || (scale > 1.0f && dist(x, y, downX, downY) > touchSlop)) {
            // A pan, or the tail of a two-finger gesture, clicks nothing.
        } else if (scale > 1.0f) {
            // Zoomed: a tap clicks once, and only on lifting.
            clickAt(contentX(downX), contentY(downY), out);
        } else {
            // Quick tap: button went down now, up follows on a short timer.
            tapDownAt(contentX(downX), contentY(downY), BUTTON_LEFT, out);
            quickUpDeadline = time + QUICK_TAP_UP_DELAY_MS;
        }
        lastX = x;
        lastY = y;
        return out;
    }

    public List<Action> cancel() {
        List<Action> out = new ArrayList<Action>();
        releaseHeld(out);
        clearDeadlines();
        pointers.clear();
        twoFingerMode = MODE_NONE;
        gestureMoved = false;
        noTap = false;
        return out;
    }

    public List<Action> releaseAll() {
        return cancel();
    }

    public List<Action> advanceTime(long now) {
        List<Action> out = new ArrayList<Action>();
        if (tapDeadline >= 0 && now >= tapDeadline && pointers.size() == 1 && scale == 1.0f) {
            tapDeadline = -1;
            if (!tapConfirmed && !longFired) {
                tapDownAt(contentX(downX), contentY(downY), BUTTON_LEFT, out);
            }
        }
        if (longDeadline >= 0 && now >= longDeadline && pointers.size() == 1) {
            longDeadline = -1;
            tapDeadline = -1;
            if (tapConfirmed) {
                out.add(new Button(BUTTON_LEFT, false));
                tapConfirmed = false;
            }
            if (!longFired) {
                tapDownAt(contentX(lastX), contentY(lastY), BUTTON_RIGHT, out);
            }
        }
        if (quickUpDeadline >= 0 && now >= quickUpDeadline) {
            quickUpDeadline = -1;
            out.add(new Button(BUTTON_LEFT, false));
            tapConfirmed = false;
            heldButton = 0;
        }
        return out;
    }

    public long nextDeadline() {
        long next = -1;
        long[] all = new long[] { tapDeadline, longDeadline, quickUpDeadline };
        for (long d : all) {
            if (d >= 0 && (next < 0 || d < next)) {
                next = d;
            }
        }
        return next;
    }

    private void beginPrimary(float x, float y, long time) {
        downX = lastX = x;
        downY = lastY = y;
        tapConfirmed = false;
        longFired = false;
        heldButton = 0;
        noTap = false;
        // Zoomed taps click on lifting, so no early button down.
        tapDeadline = scale == 1.0f ? time + TAP_CONFIRM_DELAY_MS : -1;
        longDeadline = time + LONG_PRESS_MS;
        quickUpDeadline = -1;
    }

    private void movePrimary(float x, float y, long time, List<Action> out) {
        if (tapConfirmed || longFired) {
            out.add(new Move(contentX(x), contentY(y)));
            lastX = x;
            lastY = y;
            return;
        }
        if (scale > 1.0f) {
            if (dist(x, y, downX, downY) > touchSlop) {
                tx = clampTx(tx + (x - lastX));
                ty = clampTy(ty + (y - lastY));
                emitTransform(out);
            }
            lastX = x;
            lastY = y;
            return;
        }
        if (dist(x, y, downX, downY) > LONG_PRESS_DIST_PX) {
            longDeadline = -1;
        }
        if (tapConfirmed || dist(x, y, downX, downY) > TAP_MOVE_DIST_PX) {
            tapDeadline = -1;
            tapDownAt(contentX(downX), contentY(downY), BUTTON_LEFT, out);
            out.add(new Move(contentX(x), contentY(y)));
        }
        lastX = x;
        lastY = y;
    }

    private void moveTwoFinger(List<Action> out) {
        measureTwoFinger();
        if (twoFingerMode == MODE_NONE) {
            if (Math.abs(lastDist - startDist) > touchSlop) {
                twoFingerMode = MODE_ZOOM;
                gestureMoved = true;
            } else if (dist(lastMidX, lastMidY, startMidX, startMidY) > touchSlop) {
                twoFingerMode = scale > 1.0f ? MODE_PAN : MODE_SCROLL;
                gestureMoved = true;
                scrollId = secondPointerId();
                scrollLastY = pointerY(scrollId);
            } else {
                return;
            }
        }
        if (twoFingerMode == MODE_ZOOM) {
            if (lastDist > 0 && startDist > 0) {
                applyZoom(lastMidX, lastMidY, scale * lastDist / Math.max(1.0f, startDist), out);
            }
            startDist = lastDist;
            startMidX = lastMidX;
            startMidY = lastMidY;
        } else if (twoFingerMode == MODE_SCROLL) {
            moveScroll(scrollId, pointerY(scrollId), out);
        } else if (twoFingerMode == MODE_PAN) {
            tx = clampTx(tx + (lastMidX - startMidX));
            ty = clampTy(ty + (lastMidY - startMidY));
            startMidX = lastMidX;
            startMidY = lastMidY;
            emitTransform(out);
        }
    }

    private void moveScroll(int id, float y, List<Action> out) {
        if (twoFingerMode != MODE_SCROLL || id != scrollId) {
            return;
        }
        float dy = y - scrollLastY;
        if (dy != 0) {
            out.add(new Scroll(Math.round(dy * SCROLL_SPEED)));
            scrollLastY = y;
            gestureMoved = true;
        }
    }

    private void applyZoom(float pivotX, float pivotY, float wanted, List<Action> out) {
        float next = Math.min(MAX_SCALE, Math.max(1.0f, wanted));
        // Pinching below 1.05x snaps to 1x.
        if (next < SNAP_SCALE) {
            next = 1.0f;
        }
        if (next == 1.0f) {
            scale = 1.0f;
            tx = 0;
            ty = 0;
            emitTransform(out);
            return;
        }
        float contentPivotX = (pivotX - tx) / scale;
        float contentPivotY = (pivotY - ty) / scale;
        scale = next;
        tx = clampTx(pivotX - contentPivotX * scale);
        ty = clampTy(pivotY - contentPivotY * scale);
        emitTransform(out);
    }

    private void emitTransform(List<Action> out) {
        Transform last = null;
        for (int i = out.size() - 1; i >= 0; i--) {
            if (out.get(i) instanceof Transform) {
                last = (Transform) out.get(i);
                break;
            }
        }
        if (last == null || last.scale != scale || last.tx != tx || last.ty != ty) {
            out.add(new Transform(scale, tx, ty));
        }
    }

    private void tapDownAt(int cx, int cy, int button, List<Action> out) {
        // Nudge: one pixel off first, then the real spot, so a click on
        // the spot the pointer already sits on still lands in some games.
        out.add(new Move(nudgeX(cx), cy));
        out.add(new Move(cx, cy));
        out.add(new Button(button, true));
        if (button == BUTTON_LEFT) {
            tapConfirmed = true;
        } else {
            longFired = true;
        }
        heldButton = button;
    }

    private void clickAt(int cx, int cy, List<Action> out) {
        tapDownAt(cx, cy, BUTTON_LEFT, out);
        out.add(new Button(BUTTON_LEFT, false));
        tapConfirmed = false;
        heldButton = 0;
    }

    private void releaseHeld(List<Action> out) {
        if (tapConfirmed || longFired) {
            out.add(new Button(heldButton, false));
        }
        tapConfirmed = false;
        longFired = false;
        heldButton = 0;
    }

    private void clearDeadlines() {
        tapDeadline = -1;
        longDeadline = -1;
        quickUpDeadline = -1;
    }

    private void rebaseTwoFinger() {
        if (pointers.size() == 2) {
            measureTwoFinger();
            startDist = lastDist;
            startMidX = lastMidX;
            startMidY = lastMidY;
            twoFingerMode = MODE_NONE;
        }
    }

    private void measureTwoFinger() {
        float[][] pair = pointers.values().toArray(new float[2][]);
        float[] a = pair[0];
        float[] b = pair[1];
        lastDist = dist(a[0], a[1], b[0], b[1]);
        lastMidX = (a[0] + b[0]) / 2.0f;
        lastMidY = (a[1] + b[1]) / 2.0f;
    }

    private int secondPointerId() {
        int i = 0;
        for (int id : pointers.keySet()) {
            if (i == 1) {
                return id;
            }
            i++;
        }
        return -1;
    }

    private float pointerY(int id) {
        float[] p = pointers.get(id);
        return p == null ? 0 : p[1];
    }

    private int contentX(float sx) {
        if (viewWidth <= 0 || scale <= 0) {
            return 0;
        }
        return clampInt(Math.round((sx - tx) / scale), 0, viewWidth);
    }

    private int contentY(float sy) {
        if (viewHeight <= 0 || scale <= 0) {
            return 0;
        }
        return clampInt(Math.round((sy - ty) / scale), 0, viewHeight);
    }

    private int nudgeX(int cx) {
        if (cx + 1 <= viewWidth) {
            return cx + 1;
        }
        return Math.max(0, cx - 1);
    }

    private float clampTx(float value) {
        // The picture never leaves a gap at the edges.
        return Math.min(0, Math.max(viewWidth - scale * viewWidth, value));
    }

    private float clampTy(float value) {
        return Math.min(0, Math.max(viewHeight - scale * viewHeight, value));
    }

    private static float dist(float x1, float y1, float x2, float y2) {
        return (float) Math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2));
    }

    private static int clampInt(int value, int min, int max) {
        return Math.min(max, Math.max(min, value));
    }
}
