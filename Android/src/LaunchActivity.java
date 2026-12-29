package app.uuflow.direct;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.res.Configuration;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.util.AtomicFile;
import android.view.View;
import android.view.WindowInsets;
import android.widget.TextView;

import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;

public final class LaunchActivity extends Activity implements View.OnClickListener {
    private static final Binding binding = new Binding();
    private static final String CLIENT = "com.netease.uuremote";
    private AtomicFile record;
    private String device;
    private int status;
    private final Runnable expire = new Runnable() {
        @Override public void run() {
            if (status == R.string.waiting) show(status);
        }
    };

    @Override protected void onCreate(Bundle saved) {
        if ((getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES) {
            setTheme(android.R.style.Theme_Material_NoActionBar);
        }
        super.onCreate(saved);
        setContentView(R.layout.launch);
        if (Build.VERSION.SDK_INT >= 30) {
            findViewById(R.id.root).setOnApplyWindowInsetsListener(new View.OnApplyWindowInsetsListener() {
                @Override public WindowInsets onApplyWindowInsets(View view, WindowInsets insets) {
                    android.graphics.Insets area = insets.getInsets(WindowInsets.Type.systemBars()
                            | WindowInsets.Type.displayCutout());
                    view.setPadding(area.left, area.top, area.right, area.bottom);
                    return insets;
                }
            });
        }
        record = new AtomicFile(new File(getNoBackupFilesDir(), "device"));
        for (int id : new int[]{R.id.bind, R.id.connect, R.id.forget, R.id.back, R.id.retry}) {
            findViewById(id).setOnClickListener(this);
        }
        if (!load()) return;
        if (saved == null) handle(getIntent());
        else show(saved.getInt("status"));
    }

    private boolean load() {
        device = null;
        try {
            device = new String(record.readFully(), StandardCharsets.UTF_8);
        } catch (FileNotFoundException missing) {
            if (record.getBaseFile().exists()) { show(R.string.storage); return false; }
        } catch (IOException failed) {
            show(R.string.storage);
            return false;
        }
        return true;
    }

    @Override public void onClick(View view) {
        binding.cancel();
        int id = view.getId();
        if (id == R.id.retry) {
            if (load()) show(0);
            return;
        }
        if (status == R.string.storage && id != R.id.back) return;
        if (status == R.string.damaged && id != R.id.forget && id != R.id.back) return;
        if (id == R.id.bind && Binding.control(device) == null) {
            launch(binding.authorize(SystemClock.elapsedRealtime()), R.string.waiting);
        } else if (id == R.id.connect) {
            launch(Binding.control(device), R.string.requested);
        } else if (id == R.id.forget) {
            show(store("") ? R.string.guide : R.string.storage);
        } else if (id == R.id.back) {
            finishAndRemoveTask();
        }
    }

    @Override protected void onSaveInstanceState(Bundle saved) {
        super.onSaveInstanceState(saved);
        saved.putInt("status", status);
    }

    @Override protected void onResume() {
        super.onResume();
        if (status == R.string.waiting) show(status);
    }

    @Override protected void onDestroy() {
        findViewById(R.id.root).removeCallbacks(expire);
        if (isFinishing()) binding.cancel();
        super.onDestroy();
    }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        handle(intent);
    }

    private void handle(Intent intent) {
        // 其他程序也能打开此入口。回调只更新绑定，永远不直接发起远控。
        if (status == R.string.storage || status == R.string.damaged) return;
        if (!Intent.ACTION_VIEW.equals(intent.getAction())) {
            show(0);
            return;
        }
        Binding.Result result = binding.receive(intent.getDataString(), SystemClock.elapsedRealtime(), device);
        setIntent(new Intent(Intent.ACTION_MAIN));
        switch (result.status) {
            case unchanged: show(status); break;
            case bound: show(store(result.device) ? R.string.bound : R.string.storage); break;
            case cancelled: show(R.string.cancelled); break;
            case failed: show(R.string.failed); break;
            case invalid: show(R.string.expired); break;
        }
    }

    private boolean store(String value) {
        device = null;
        FileOutputStream stream = null;
        try {
            stream = record.startWrite();
            stream.write(value.getBytes(StandardCharsets.UTF_8));
            record.finishWrite(stream);
            stream = null;
            String written = new String(record.readFully(), StandardCharsets.UTF_8);
            if (!written.equals(value)) return false;
            device = value;
            return true;
        } catch (IOException failed) {
            if (stream != null) record.failWrite(stream);
            return false;
        }
    }

    private void show(int message) {
        View root = findViewById(R.id.root);
        root.removeCallbacks(expire);
        long now = SystemClock.elapsedRealtime();
        Binding.Screen screen = binding.screen(device, message == R.string.storage, now);
        boolean bound = screen == Binding.Screen.connectedTarget;
        if (screen == Binding.Screen.retry) message = R.string.storage;
        if (screen == Binding.Screen.damaged) message = R.string.damaged;
        if (binding.waiting(now)) {
            message = R.string.waiting;
            root.postDelayed(expire, binding.remaining(now));
        } else if (message == R.string.waiting) {
            message = R.string.expired;
        }
        status = message;
        TextView state = findViewById(R.id.state);
        state.setText(message != 0 ? message : bound ? R.string.bound : R.string.guide);
        findViewById(R.id.connect).setVisibility(bound ? View.VISIBLE : View.GONE);
        findViewById(R.id.forget).setVisibility(bound || screen == Binding.Screen.damaged ? View.VISIBLE : View.GONE);
        findViewById(R.id.bind).setVisibility(screen == Binding.Screen.choose ? View.VISIBLE : View.GONE);
        findViewById(R.id.retry).setVisibility(screen == Binding.Screen.retry ? View.VISIBLE : View.GONE);
    }

    private void launch(String url, int message) {
        if (url == null) { show(R.string.guide); return; }
        Intent request = new Intent(Intent.ACTION_VIEW, Uri.parse(url)).setPackage(CLIENT);
        if (request.resolveActivity(getPackageManager()) != null) {
            try {
                startActivity(request);
                show(message);
                return;
            } catch (ActivityNotFoundException | SecurityException unavailable) {
                // 客户端可能在查询之后卸载或停用。只提示重试，不能把标识交给其他处理器。
            }
        }
        binding.cancel();
        show(R.string.unavailable);
    }
}
