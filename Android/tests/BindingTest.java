package app.uuflow.direct;

import java.net.URI;
import java.util.UUID;

public class BindingTest {
    static int count;
    static void check(boolean ok) {
        if (!ok) throw new AssertionError("case " + (count + 1));
        count++;
    }

    static String begin(Binding binding) {
        String link = binding.authorize(100);
        check(link.startsWith("uuremote://external/device/authorize?callback=uuflowdirect%3A%2F%2Fbinding&nonce="));
        return UUID.fromString(link.substring(link.lastIndexOf('=') + 1)).toString();
    }

    public static void main(String[] args) {
        String prefix = "uuflowdirect://binding?";
        Binding b = new Binding();
        String stale = begin(b);
        String latest = begin(b);
        check(!stale.equals(latest));
        String ok = prefix + "anonymous_device_id=a%2Bb%2Fc%3D&nonce=" + latest;
        for (String url : new String[]{
            null, "", "bad", prefix, prefix + "nonce=" + stale + "&anonymous_device_id=a",
            ok + "&error=logout", ok + "&nonce=" + latest, ok + "&anonymous_device_id=b",
            ok + "#fragment", ok + "&other=c", ok.replace("binding", "binding.evil"),
            ok.replace("binding", "user@binding"), ok.replace("binding", "binding:9"),
            ok.replace("binding", "binding/"), ok.replace("uuflowdirect", "https"),
            ok.replace("a%2Bb%2Fc%3D", ""), ok.replace("a%2Bb%2Fc%3D", "%00"),
            ok.replace("a%2Bb%2Fc%3D", "%FF"), ok.replace("a%2Bb%2Fc%3D", "a%0A"),
            ok + "&%6Eonce=" + latest, ok.replace("%2B", "%4x"), ok + "&"
        }) check(b.receive(url, 200).status == Binding.Status.invalid);
        Binding.Result result = b.receive(ok, 300);
        check(result.status == Binding.Status.bound && result.device.equals("a+b/c="));
        check(b.receive(ok, 301).status == Binding.Status.invalid);
        String link = Binding.control(result.device);
        check(link.equals("uuremote://external/device/control?anonymous_device_id=a%2Bb%2Fc%3D&window_type=0"));
        check(URI.create(link).getFragment() == null);
        check(Binding.control("") == null && Binding.control(null) == null);
        check(Binding.control("a&window_type=1").contains("a%26window_type%3D1&window_type=0"));
        String cancel = prefix + "error=user_cancel&nonce=" + begin(b);
        check(b.receive(cancel, 300).status == Binding.Status.cancelled);
        check(b.receive(cancel, 301).status == Binding.Status.invalid);
        String unknown = prefix + "error=other&nonce=" + begin(b);
        check(b.receive(unknown, 300).status == Binding.Status.failed);
        for (long now : new long[] {99, 300099, 300100}) {
            String request = prefix + "anonymous_device_id=abc&nonce=" + begin(b);
            check((b.receive(request, now).status == Binding.Status.bound) == (now == 300099));
            check(b.receive(request, 200).status == Binding.Status.invalid);
        }
        String forgotten = prefix + "anonymous_device_id=abc&nonce=" + begin(b);
        b.cancel();
        check(b.receive(forgotten, 300).status == Binding.Status.invalid);
        check(!b.waiting(300));
        begin(b);
        check(b.waiting(300099));
        check(b.remaining(300099) == 1 && b.remaining(300100) == 0);
        check(!b.waiting(300100) && !b.waiting(200));
        check(!new Binding().waiting(200));
        check(b.receive(ok, 301, result.device).status == Binding.Status.unchanged);
        begin(b);
        check(b.receive(ok, 302, null).status == Binding.Status.unchanged && b.waiting(302));
        check(b.screen(null, true, 303) == Binding.Screen.retry && !b.waiting(304));
        check(b.screen("old", true, 305) == Binding.Screen.retry);
        check(b.screen("old", false, 306) == Binding.Screen.connectedTarget);
        begin(b);
        check(b.screen("old", false, 307) == Binding.Screen.retry && !b.waiting(308));
        check(b.screen("", false, 309) == Binding.Screen.choose);
        check(b.screen("bad id", false, 310) == Binding.Screen.damaged);
        check(b.screen("bad id", true, 311) == Binding.Screen.retry);
        System.out.println(count + " binding checks passed");
    }
}
