package com.limelight;

import android.view.KeyEvent;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class TsumigeKeys {
    public static final int MAX = 6;

    public static final class Key {
        public final String label;
        public final int code;

        public Key(String label, int code) {
            this.label = label;
            this.code = code;
        }

        @Override
        public boolean equals(Object other) {
            return other instanceof Key && label.equals(((Key) other).label);
        }

        @Override
        public int hashCode() {
            return label.hashCode();
        }

        @Override
        public String toString() {
            return label;
        }
    }

    public static final List<List<Key>> ROWS;
    private static final Map<String, Key> BY_LABEL;

    static {
        Map<String, Key> byLabel = new LinkedHashMap<String, Key>();
        List<List<Key>> rows = new ArrayList<List<Key>>();
        rows.add(list(byLabel,
                "Esc", KeyEvent.KEYCODE_ESCAPE,
                "Ctrl", KeyEvent.KEYCODE_CTRL_LEFT,
                "Shift", KeyEvent.KEYCODE_SHIFT_LEFT,
                "Alt", KeyEvent.KEYCODE_ALT_LEFT,
                "Tab", KeyEvent.KEYCODE_TAB));
        rows.add(list(byLabel,
                "Space", KeyEvent.KEYCODE_SPACE,
                "Enter", KeyEvent.KEYCODE_ENTER,
                "PgUp", KeyEvent.KEYCODE_PAGE_UP,
                "PgDn", KeyEvent.KEYCODE_PAGE_DOWN));
        rows.add(list(byLabel,
                "\u2190", KeyEvent.KEYCODE_DPAD_LEFT,
                "\u2191", KeyEvent.KEYCODE_DPAD_UP,
                "\u2193", KeyEvent.KEYCODE_DPAD_DOWN,
                "\u2192", KeyEvent.KEYCODE_DPAD_RIGHT));
        List<Key> letters = new ArrayList<Key>();
        for (char c = 'A'; c <= 'Z'; c++) {
            letters.add(register(byLabel,
                    String.valueOf(c), KeyEvent.KEYCODE_A + (c - 'A')));
        }
        rows.addAll(chunk(letters, 6));
        List<Key> digits = new ArrayList<Key>();
        String digitLabels = "1234567890";
        int[] digitCodes = {
                KeyEvent.KEYCODE_1, KeyEvent.KEYCODE_2, KeyEvent.KEYCODE_3,
                KeyEvent.KEYCODE_4, KeyEvent.KEYCODE_5, KeyEvent.KEYCODE_6,
                KeyEvent.KEYCODE_7, KeyEvent.KEYCODE_8, KeyEvent.KEYCODE_9,
                KeyEvent.KEYCODE_0,
        };
        for (int i = 0; i < digitLabels.length(); i++) {
            digits.add(register(byLabel,
                    digitLabels.substring(i, i + 1), digitCodes[i]));
        }
        rows.addAll(chunk(digits, 6));
        List<Key> functions = new ArrayList<Key>();
        for (int i = 1; i <= 12; i++) {
            functions.add(register(byLabel, "F" + i, KeyEvent.KEYCODE_F1 + (i - 1)));
        }
        rows.addAll(chunk(functions, 6));
        List<List<Key>> frozen = new ArrayList<List<Key>>();
        for (List<Key> row : rows) {
            frozen.add(Collections.unmodifiableList(row));
        }
        ROWS = Collections.unmodifiableList(frozen);
        BY_LABEL = Collections.unmodifiableMap(byLabel);
    }

    public static List<Key> parse(String saved) {
        List<Key> keys = new ArrayList<Key>();
        if (saved == null || saved.isEmpty()) {
            return keys;
        }
        for (String part : saved.split(",")) {
            if (keys.size() >= MAX) {
                break;
            }
            Key key = BY_LABEL.get(part.trim());
            if (key != null) {
                keys.add(key);
            }
        }
        return keys;
    }

    public static String format(List<Key> keys) {
        StringBuilder out = new StringBuilder();
        if (keys == null) {
            return "";
        }
        int count = 0;
        for (Key key : keys) {
            if (count >= MAX) {
                break;
            }
            if (count > 0) {
                out.append(',');
            }
            out.append(key.label);
            count++;
        }
        return out.toString();
    }

    private static Key register(Map<String, Key> byLabel, String label, int code) {
        Key key = new Key(label, code);
        byLabel.put(label, key);
        return key;
    }

    private static List<Key> list(Map<String, Key> byLabel, Object... labelsAndCodes) {
        List<Key> row = new ArrayList<Key>();
        for (int i = 0; i < labelsAndCodes.length; i += 2) {
            row.add(register(byLabel,
                    (String) labelsAndCodes[i], (Integer) labelsAndCodes[i + 1]));
        }
        return row;
    }

    private static List<List<Key>> chunk(List<Key> keys, int size) {
        List<List<Key>> rows = new ArrayList<List<Key>>();
        for (int i = 0; i < keys.size(); i += size) {
            rows.add(new ArrayList<Key>(
                    keys.subList(i, Math.min(i + size, keys.size()))));
        }
        return rows;
    }
}
