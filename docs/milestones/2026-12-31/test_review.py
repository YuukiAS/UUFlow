"""纯临时目录的协议测试。所有样例均为虚构数据，不接触实际送审目录。"""
import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from review import CASES, digest, verify

GOAL = 'a' * 40


class ReviewTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def packet(self, stage='M1', prior=None, n=1, omit=None):
        p = self.root / f"{stage}-R{n:02d}.zip"
        manifest = dict(packet=p.name, goal=GOAL, uuflow='b'*40, helper='c'*40,
                        builds={"demo": 'd'*64}, parent=prior)
        with ZipFile(p, 'w') as z:
            z.writestr("manifest.json", json.dumps(manifest))
            for f in ['audit.md', 'review.md', 'changes.diff', 'evidence/log.txt']:
                z.writestr(f, 'demo')
            for c in CASES[stage].split():
                if c != omit:
                    z.writestr('cases/'+c+'.md', 'demo')
        return p

    def simulated(self, p, result='PASS', carry=None):
        f = p.with_suffix('.review.json')
        f.write_text(json.dumps(dict(packet=p.name, sha256=digest(p), verdict=result,
                                     checked=['demo'], findings=[], carry=carry or [])))
        return digest(f)

    def check(self, p, preflight=False, goal=GOAL):
        with contextlib.redirect_stdout(io.StringIO()):
            verify(p, goal, preflight)

    def test_preflight_is_not_pass(self):
        p = self.packet()
        self.check(p, True)
        with self.assertRaises(FileNotFoundError):
            self.check(p)

    def test_missing_case(self):
        with self.assertRaises(ValueError):
            self.check(self.packet(omit='T2'), True)

    def test_negative_decisions(self):
        p = self.packet()
        for verdict in ('REWORK', 'BLOCKED', 'pass', ''):
            self.simulated(p, verdict)
            with self.assertRaises(ValueError):
                self.check(p)

    def test_updated_archive(self):
        p = self.packet()
        self.simulated(p)
        with ZipFile(p,'a') as z:
            z.writestr('evidence/change', 'delta')
        with self.assertRaises(ValueError):
            self.check(p)

    def test_old_round(self):
        p = self.packet()
        self.simulated(p)
        self.packet(n=2)
        with self.assertRaises(ValueError):
            self.check(p)

    def test_wrong_goal(self):
        with self.assertRaises(ValueError):
            self.check(self.packet(), True, 'f'*40)

    def test_skip(self):
        with self.assertRaises(ValueError):
            self.check(self.packet('M2'), True)

    def test_wrong_parent(self):
        self.simulated(self.packet())
        with self.assertRaises(ValueError):
            self.check(self.packet('M2','f'*64), True)

    def test_full_chain_and_unresolved_final(self):
        parent = None
        for stage in CASES:
            p = self.packet(stage, parent)
            parent = self.simulated(p)
            self.check(p)
        self.simulated(p, carry=['pending'])
        with self.assertRaises(ValueError):
            self.check(p)

    def test_bad_path(self):
        p = self.packet()
        with ZipFile(p,'a') as z:
            z.writestr('../bad', 'demo')
        with self.assertRaises(ValueError):
            self.check(p, True)
