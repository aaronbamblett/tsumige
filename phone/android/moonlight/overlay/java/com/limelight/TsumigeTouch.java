package com.limelight;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class TsumigeTouch {
    public static final int BUTTON_LEFT = 0x01;
    public static final int BUTTON_RIGHT = 0x03;

    public abstract static class Action {
        private Action() {}
    }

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

    public static final class Scroll extends Action {
        public final int amount;
        public Scroll(int amount) {
            this.amount = amount;
        }
    }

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

    public static final class Finger {
        public final int id;
        public final float x;
        public final float y;
        public Finger(int id, float x, float y) {
            this.id = id;
            this.x = x;
            this.y = y;
        }
    }

    private static final long LONG_PRESS_MS = 650;
    private static final long CLICK_UP_DELAY_MS = 100;
    private static final long DOUBLE_TAP_MS = 250;
    private static final float DOUBLE_TAP_DIST_PX = 60;
    private static final float DRAG_DIST_PX = 20;
    private static final int SCROLL_SPEED = 3;
    private static final float MAX_SCALE = 4.0f;
    private static final float SNAP_SCALE = 1.05f;

    private static final int SINGLE_IDLE = 0;
    private static final int SINGLE_WAITING = 1;
    private static final int SINGLE_DRAGGING = 2;
    private static final int SINGLE_RIGHT = 3;
    private static final int SINGLE_PANNING = 4;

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
    private int singleState = SINGLE_IDLE;
    private float downX;
    private float downY;
    private float lastX;
    private float lastY;
    private int heldButton;
    private long longDeadline = -1;
    private long quickUpDeadline = -1;
    private float lastClickX;
    private float lastClickY;
    private long lastClickTime = -1;
    private boolean afterTwo;

    private int twoFingerMode = MODE_NONE;
    private float startDist;
    private float startMidX;
    private float startMidY;
    private float lastDist;
    private float lastMidX;
    private float lastMidY;
    private float baseScale = 1.0f;
    private float baseDist;
    private float baseContentX;
    private float baseContentY;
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
        if (quickUpDeadline >= 0) {
            out.add(new Button(BUTTON_LEFT, false));
            quickUpDeadline = -1;
            heldButton = 0;
        }
        pointers.put(id, new float[] { x, y });
        if (pointers.size() == 1) {
            if (afterTwo) {
                lastX = x;
                lastY = y;
            } else {
                beginWaiting(x, y, time);
            }
        } else {
            releaseSingle(out);
            longDeadline = -1;
            if (panZoomEnabled) {
                twoFingerMode = MODE_NONE;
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

    public List<Action> moveAll(List<Finger> fingers, long time) {
        List<Action> out = new ArrayList<Action>();
        for (Finger finger : fingers) {
            float[] pos = pointers.get(finger.id);
            if (pos != null) {
                pos[0] = finger.x;
                pos[1] = finger.y;
            }
        }
        if (pointers.size() == 1) {
            if (afterTwo) {
                moveAfterTwo(out);
            } else {
                moveSingle(time, out);
            }
        } else if (pointers.size() == 2) {
            if (panZoomEnabled) {
                moveTwoFinger(out);
            } else {
                twoFingerMode = MODE_SCROLL;
                if (scrollId < 0 || !pointers.containsKey(scrollId)) {
                    scrollId = secondPointerId();
                    scrollLastY = pointerY(scrollId);
                }
                moveScroll(out);
            }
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
            if (scale < SNAP_SCALE && scale != 1.0f) {
                scale = 1.0f;
                tx = 0;
                ty = 0;
                out.add(new Transform(scale, tx, ty));
            }
            if (pointers.size() == 1) {
                Map.Entry<Integer, float[]> rest = pointers.entrySet().iterator().next();
                float[] p = rest.getValue();
                lastX = p[0];
                lastY = p[1];
                afterTwo = true;
                singleState = SINGLE_IDLE;
                longDeadline = -1;
            }
            return out;
        }
        longDeadline = -1;
        if (afterTwo) {
            afterTwo = false;
            singleState = SINGLE_IDLE;
            lastX = x;
            lastY = y;
            return out;
        }
        if (singleState == SINGLE_DRAGGING || singleState == SINGLE_RIGHT) {
            out.add(new Button(heldButton, false));
            heldButton = 0;
            singleState = SINGLE_IDLE;
        } else if (singleState == SINGLE_PANNING) {
            singleState = SINGLE_IDLE;
        } else if (singleState == SINGLE_WAITING) {
            float clickX = downX;
            float clickY = downY;
            if (lastClickTime >= 0 && time - lastClickTime <= DOUBLE_TAP_MS
                    && dist(downX, downY, lastClickX, lastClickY) <= DOUBLE_TAP_DIST_PX) {
                clickX = lastClickX;
                clickY = lastClickY;
            }
            tapDownAt(contentX(clickX), contentY(clickY), BUTTON_LEFT, out);
            quickUpDeadline = time + CLICK_UP_DELAY_MS;
            singleState = SINGLE_IDLE;
            lastClickX = clickX;
            lastClickY = clickY;
            lastClickTime = time;
        }
        lastX = x;
        lastY = y;
        return out;
    }

    public List<Action> cancel() {
        List<Action> out = new ArrayList<Action>();
        releaseSingle(out);
        if (quickUpDeadline >= 0) {
            out.add(new Button(BUTTON_LEFT, false));
            quickUpDeadline = -1;
            heldButton = 0;
        }
        pointers.clear();
        singleState = SINGLE_IDLE;
        afterTwo = false;
        twoFingerMode = MODE_NONE;
        longDeadline = -1;
        return out;
    }

    public List<Action> releaseAll() {
        return cancel();
    }

    public List<Action> advanceTime(long now) {
        List<Action> out = new ArrayList<Action>();
        if (singleState == SINGLE_WAITING && !afterTwo && pointers.size() == 1
                && longDeadline >= 0 && now >= longDeadline) {
            longDeadline = -1;
            tapDownAt(contentX(downX), contentY(downY), BUTTON_RIGHT, out);
            singleState = SINGLE_RIGHT;
        }
        if (quickUpDeadline >= 0 && now >= quickUpDeadline) {
            quickUpDeadline = -1;
            out.add(new Button(BUTTON_LEFT, false));
            heldButton = 0;
        }
        return out;
    }

    public long nextDeadline() {
        long next = -1;
        long[] all = new long[] { longDeadline, quickUpDeadline };
        for (long d : all) {
            if (d >= 0 && (next < 0 || d < next)) {
                next = d;
            }
        }
        return next;
    }

    private void beginWaiting(float x, float y, long time) {
        downX = lastX = x;
        downY = lastY = y;
        singleState = SINGLE_WAITING;
        heldButton = 0;
        longDeadline = time + LONG_PRESS_MS;
    }

    private void moveSingle(long time, List<Action> out) {
        float[] pos = pointers.values().iterator().next();
        float x = pos[0];
        float y = pos[1];
        if (singleState == SINGLE_DRAGGING || singleState == SINGLE_RIGHT) {
            out.add(new Move(contentX(x), contentY(y)));
            lastX = x;
            lastY = y;
            return;
        }
        if (singleState == SINGLE_PANNING) {
            tx = clampTx(tx + (x - lastX));
            ty = clampTy(ty + (y - lastY));
            emitTransform(out);
            lastX = x;
            lastY = y;
            return;
        }
        if (singleState != SINGLE_WAITING) {
            lastX = x;
            lastY = y;
            return;
        }
        if (scale > 1.0f) {
            if (dist(x, y, downX, downY) > touchSlop) {
                singleState = SINGLE_PANNING;
                longDeadline = -1;
                tx = clampTx(tx + (x - lastX));
                ty = clampTy(ty + (y - lastY));
                emitTransform(out);
            }
            lastX = x;
            lastY = y;
            return;
        }
        if (dist(x, y, downX, downY) > DRAG_DIST_PX) {
            singleState = SINGLE_DRAGGING;
            longDeadline = -1;
            tapDownAt(contentX(downX), contentY(downY), BUTTON_LEFT, out);
            out.add(new Move(contentX(x), contentY(y)));
        }
        lastX = x;
        lastY = y;
    }

    private void moveAfterTwo(List<Action> out) {
        float[] pos = pointers.values().iterator().next();
        float x = pos[0];
        float y = pos[1];
        if (scale > 1.0f && (x != lastX || y != lastY)) {
            tx = clampTx(tx + (x - lastX));
            ty = clampTy(ty + (y - lastY));
            emitTransform(out);
        }
        lastX = x;
        lastY = y;
    }

    private void moveTwoFinger(List<Action> out) {
        measureTwoFinger();
        if (twoFingerMode == MODE_NONE) {
            if (Math.abs(lastDist - startDist) > touchSlop) {
                twoFingerMode = MODE_ZOOM;
                baseScale = scale;
                baseDist = lastDist;
                baseContentX = (lastMidX - tx) / scale;
                baseContentY = (lastMidY - ty) / scale;
            } else if (dist(lastMidX, lastMidY, startMidX, startMidY) > touchSlop) {
                if (scale > 1.0f) {
                    twoFingerMode = MODE_PAN;
                    startMidX = lastMidX;
                    startMidY = lastMidY;
                } else {
                    twoFingerMode = MODE_SCROLL;
                    scrollId = secondPointerId();
                    scrollLastY = pointerY(scrollId);
                }
            } else {
                return;
            }
        }
        if (twoFingerMode == MODE_ZOOM) {
            if (lastDist > 0 && baseDist > 0) {
                float wanted = baseScale * lastDist / baseDist;
                float next = Math.min(MAX_SCALE, Math.max(1.0f, wanted));
                if (next == 1.0f) {
                    scale = 1.0f;
                    tx = 0;
                    ty = 0;
                    emitTransform(out);
                } else {
                    scale = next;
                    tx = clampTx(lastMidX - baseContentX * scale);
                    ty = clampTy(lastMidY - baseContentY * scale);
                    emitTransform(out);
                }
            }
        } else if (twoFingerMode == MODE_SCROLL) {
            moveScroll(out);
        } else if (twoFingerMode == MODE_PAN) {
            tx = clampTx(tx + (lastMidX - startMidX));
            ty = clampTy(ty + (lastMidY - startMidY));
            startMidX = lastMidX;
            startMidY = lastMidY;
            emitTransform(out);
        }
    }

    private void moveScroll(List<Action> out) {
        if (twoFingerMode != MODE_SCROLL) {
            return;
        }
        float[] pos = pointers.get(scrollId);
        if (pos == null) {
            return;
        }
        float y = pos[1];
        float dy = y - scrollLastY;
        if (dy != 0) {
            out.add(new Scroll(Math.round(dy * SCROLL_SPEED)));
            scrollLastY = y;
        }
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
        out.add(new Move(nudgeX(cx), cy));
        out.add(new Move(cx, cy));
        out.add(new Button(button, true));
        heldButton = button;
    }

    private void releaseSingle(List<Action> out) {
        if (singleState == SINGLE_DRAGGING || singleState == SINGLE_RIGHT) {
            out.add(new Button(heldButton, false));
        }
        singleState = SINGLE_IDLE;
        heldButton = 0;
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
