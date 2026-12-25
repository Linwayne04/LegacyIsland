#!/usr/bin/env python3
"""驗證 PBX 產生器的 target membership、可重現性與隔離限制。"""
import importlib.util
import json
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('generator', ROOT/'scripts/generate-legacy-project.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
SOURCE = ROOT/'Upstream/RecognizeMe'

class ProjectTests(unittest.TestCase):
    def prepare(self, directory):
        # 使用原本的診斷副本建立器，確保真實檔案與目標規則一致。
        path = pathlib.Path(directory)
        subprocess.run(['python3', str(ROOT/'scripts/prepare-source-probe.py'), str(SOURCE), str(path)], check=True, stdout=subprocess.DEVNULL)
        return path

    def test_source_not_modified(self):
        original = SOURCE/'RecognizeMe.xcodeproj/project.xcproj'
        before = original.read_bytes()
        with self.assertRaises(ValueError):
            module.generate(SOURCE,'12.0')
        self.assertEqual(original.read_bytes(),before)
        self.assertFalse((original.parent/'project.pbxproj').exists())

    def test_membership_and_format(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self.prepare(pathlib.Path(tmp)/'probe')
            inv = module.generate(root,'12.0')
            project=root/'RecognizeMe.xcodeproj/project.pbxproj'
            subprocess.run(['plutil','-lint','--',str(project)],check=True,stdout=subprocess.DEVNULL)
            shared={p.relative_to(SOURCE).as_posix() for p in (SOURCE/'RecognizeMeShared').rglob('*.swift')}
            for target in ['RecognizeMe','RecognizeMeSettings']:
                local={p.relative_to(SOURCE).as_posix() for p in (SOURCE/target).rglob('*.swift')}
                actual=set(inv['membership'][target]['sources'])
                self.assertEqual(actual,local|shared)
                self.assertFalse(any(p.startswith(('Resources/Models','Models/AntiSpoofLiveness')) for p in inv['membership'][target]['resources']))
            self.assertTrue(inv['compile_only']);self.assertFalse(inv['authentication_approved'])
            text=project.read_text()
            for term in ['SWIFT_DEFAULT_ACTOR_ISOLATION','MainActor','local.compileonly.RecognizeMe','CODE_SIGNING_ALLOWED','Sparkle','ab7d71291238df6e0492143b120c9b696a35f603']:
                self.assertIn(term,text)
            self.assertFalse((project.parent/'project.xcproj').exists())
            self.assertTrue((root/'source-project-diagnostic.json').is_file())

    def test_deterministic_and_target(self):
        with tempfile.TemporaryDirectory() as tmp:
            a=module.generate(self.prepare(pathlib.Path(tmp)/'a'),'12.0')
            b=module.generate(self.prepare(pathlib.Path(tmp)/'b'),'12.0')
            c=module.generate(self.prepare(pathlib.Path(tmp)/'c'),'15.0')
            self.assertEqual(a['project_sha256'],b['project_sha256'])
            self.assertNotEqual(a['project_sha256'],c['project_sha256'])
            self.assertEqual(a['membership'],c['membership'])

    def test_reject_unfiltered_models(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=self.prepare(pathlib.Path(tmp)/'probe')
            project=root/'RecognizeMe.xcodeproj/project.xcproj'
            cfg=json.loads(project.read_text());cfg['files'].append({'path':'Resources/Models','type':'folder','target-membership':['RecognizeMe/resources']});project.write_text(json.dumps(cfg))
            with self.assertRaises(ValueError): module.generate(root,'12.0')
            self.assertTrue(project.exists())

if __name__ == '__main__': unittest.main(verbosity=2)
