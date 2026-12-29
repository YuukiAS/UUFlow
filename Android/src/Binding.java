package app.uuflow.direct;

import java.io.UnsupportedEncodingException;
import java.net.URI;
import java.net.URLDecoder;
import java.net.URLEncoder;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;

/** 只在发起绑定的进程内接受一次回调。匿名设备标识不能证明已建立远控会话。 */
final class Binding {
    private static final String ENDPOINT = "uuremote://external/device/";
    private static final String CALLBACK = "uuflowdirect://binding";
    private String pending;
    private long start;

    enum Status { invalid, cancelled, failed, bound, unchanged }
    enum Screen { choose, connectedTarget, retry, damaged }

    Screen screen(String current, boolean storageFailed, long now) {
        boolean recorded = current != null && !current.isEmpty();
        if (storageFailed || (recorded && waiting(now))) {
            cancel();
            return Screen.retry;
        }
        if (recorded && !valid(current)) return Screen.damaged;
        return recorded ? Screen.connectedTarget : Screen.choose;
    }

    static final class Result {
        final Status status;
        final String device;
        Result(Status status, String device) {
            this.status = status;
            this.device = device;
        }
    }

    String authorize(long now) {
        pending = UUID.randomUUID().toString();
        start = now;
        return ENDPOINT + "authorize?callback=" + encode(CALLBACK) + "&nonce=" + pending;
    }

    void cancel() { pending = null; }

    boolean waiting(long now) {
        if (now < start || now - start >= 300000) cancel();
        return pending != null;
    }

    long remaining(long now) {
        return waiting(now) ? 300000 - (now - start) : 0;
    }

    Result receive(String url, long now, String current) {
        if (control(current) != null) {
            cancel();
            return new Result(Status.unchanged, null);
        }
        Result result = receive(url, now);
        // 上一次的回调不能把仍在进行的绑定改成失败。
        if (result.status == Status.invalid && waiting(now)) return new Result(Status.unchanged, null);
        return result;
    }

    Result receive(String url, long now) {
        Result invalid = new Result(Status.invalid, null);
        if (!waiting(now)) return invalid;
        if (url == null || url.length() > 8192 || !url.startsWith(CALLBACK + "?")) return invalid;
        Map<String, String> fields = new HashMap<>();
        try {
            URI uri = URI.create(url);
            if (uri.getRawFragment() != null || uri.getRawQuery() == null) return invalid;
            for (String field : uri.getRawQuery().split("&", -1)) {
                int split = field.indexOf('=');
                if (split < 1) return invalid;
                String name = field.substring(0, split);
                // 匿名标识中的加号属于值，不能按表单空格处理。
                String value = URLDecoder.decode(field.substring(split + 1).replace("+", "%2B"), "UTF-8");
                if (!valid(value) || fields.put(name, value) != null) return invalid;
            }
        } catch (IllegalArgumentException malformed) {
            return invalid;
        } catch (UnsupportedEncodingException impossible) {
            throw new AssertionError(impossible);
        }
        if (fields.size() != 2 || !pending.equals(fields.get("nonce"))) return invalid;
        String device = fields.get("anonymous_device_id");
        String error = fields.get("error");
        if (device == null && error == null) return invalid;
        cancel();
        if (device != null) return new Result(Status.bound, device);
        return new Result("user_cancel".equals(error) ? Status.cancelled : Status.failed, null);
    }

    private static boolean valid(String value) {
        if (value == null || value.isEmpty() || value.length() > 2048) return false;
        for (int i = 0; i < value.length(); ++i) {
            if (value.charAt(i) < 33 || value.charAt(i) > 126) return false;
        }
        return true;
    }

    static String control(String device) {
        if (!valid(device)) return null;
        return ENDPOINT + "control?anonymous_device_id=" + encode(device) + "&window_type=0";
    }

    private static String encode(String value) {
        try {
            return URLEncoder.encode(value, "UTF-8");
        } catch (UnsupportedEncodingException impossible) {
            throw new AssertionError(impossible);
        }
    }
}
