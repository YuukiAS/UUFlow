import io
import unittest

from workspace_timing import sessions


class TimingTests(unittest.TestCase):
    def test_separate_connections_and_redact(self):
        stream = io.StringIO("""[12:10] [info] 工作区 连接 +0 ms
[12:10] [info] 工作区 取得控制端 +55 ms
[12:10] [info] secret 工作区 首页控件已启用 +2 ms
[12:10] [info] 工作区 首页控件已启用 +122 ms
[12:10] [info] 工作区 首页控件已启用 +130 ms
[12:10] [info] 工作区 首个窗口可选 +201 ms
[12:10] [info] 工作区 连接 +0 ms
[12:10] [info] 工作区 private +210 ms
[12:10] [info] 工作区 首页控件已启用 +210 ms secret
""")
        rows = list(sessions(stream))
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows[0]['host_ms']['首页控件已启用'], 122)
        self.assertEqual(rows[0]['host_ms']['首个窗口可选'], 201)
        self.assertEqual(rows[1]['host_ms'], {'连接': 0})
        self.assertIn('首个窗口可选', rows[1]['missing'])

    def test_cold_hot_and_no_clock_reversal(self):
        rows = list(sessions([
            f"[2026-12-20 21:00:00.170] [info] 工作区 {key} +{ms} ms"
            for start, end in [(1400, 1450), (190, 199), (100, 99)]
            for key, ms in [("连接", 0), ("首页面板已显示", start-90), ("首页控件已启用", start),
                            ("首次选择窗口", start), ("首个窗口已置前", end)]
        ]))
        self.assertEqual([r['interval_ms'].get('first_selection_to_first_front') for r in rows], [50, 9, None])
        self.assertEqual(rows[0]['interval_ms']['panel_to_enabled'], 90)
        self.assertNotIn('snapshot', rows[2]['interval_ms'])

    def test_interrupted_stream(self):
        def stream():
            yield '[12:10] [info] 工作区 连接 +0 ms'
            yield '[12:10] [info] 工作区 目录完成 +215 ms'
            raise KeyboardInterrupt()
        self.assertEqual(list(sessions(stream()))[0]['host_ms']['目录完成'], 215)

    def test_no_session_no_output(self):
        self.assertFalse(list(sessions(['[time] [info] 工作区 目录完成 +1 ms'])))
