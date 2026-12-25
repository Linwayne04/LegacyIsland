#!/usr/bin/env python3
# 在 Linux 測試計畫、錯誤解析、退出狀態及非 Mac 拒絕行為。
import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import json
import sys

spec = importlib.util.spec_from_file_location('diag', Path(__file__).with_name('collect-native-diagnostics.py'))
diag = importlib.util.module_from_spec(spec); spec.loader.exec_module(diag)

class DiagnosticTests(unittest.TestCase):
    def test_plan(self):
        names = [x[0] for x in diag.plan(Path('/source'), Path('/work'))]
        self.assertEqual(names, ['LegacyIsland','islandctl','rmresearch','EnrollmentRingPreview','RecognizeMe-12.0','RecognizeMe-15.0'])
    def test_core_only_plan(self):
        # 舊版 Xcode 不必解析 RecognizeMe 的依賴即可測試獨立工具。
        self.assertEqual([x[0] for x in diag.plan(Path('/source'), Path('/work'), True)], ['LegacyIsland','islandctl','rmresearch'])
    def test_errors(self):
        self.assertEqual(diag.errors_from('a.swift:1:2: error: missing\nwarning: hello\na.swift:1:2: error: missing\nxcodebuild: error: bad'), ['a.swift:1:2: error: missing','xcodebuild: error: bad'])
    def test_exit_status(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); r=diag.run_step('probe',[sys.executable,'-c','import sys; print("error: demo"); sys.exit(3)'],root,root)
            self.assertEqual(r['exit_code'],3); self.assertIn('error: demo',r['diagnostics'])
    def test_non_mac_refusal(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)/'result'
            with patch.object(sys,'argv',['diag',str(root)]),patch.object(diag.platform,'system',return_value='Linux'):
                self.assertEqual(diag.main(),2)
            report=json.loads((root/'summary.json').read_text());self.assertFalse(report['sdk_build_attempted']);self.assertFalse(report['authentication_approved'])

if __name__ == '__main__': unittest.main(verbosity=2)
