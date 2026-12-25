# 單元測試：不使用臉部資料，測試權重完整性檢查邏輯。
import hashlib, importlib.util, pathlib, tempfile, unittest
spec = importlib.util.spec_from_file_location("inventory", pathlib.Path(__file__).with_name("model-inventory.py"))
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
class IntegrityTests(unittest.TestCase):
    def test_all_states(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = pathlib.Path(tmp) / "model.bin"
            data = b"synthetic fixture"; expected = (len(data), hashlib.sha256(data).hexdigest())
            self.assertEqual(mod.inspect_file(p, expected), "missing")
            p.write_bytes(b"version https://git-lfs.github.com/spec/v1\n"); self.assertEqual(mod.inspect_file(p, expected), "lfs-pointer")
            p.write_bytes(b"wrong"); self.assertEqual(mod.inspect_file(p, expected), "size-mismatch")
            p.write_bytes(b"x" * len(data)); self.assertEqual(mod.inspect_file(p, expected), "sha256-mismatch")
            p.write_bytes(data); self.assertEqual(mod.inspect_file(p, expected), "verified")
if __name__ == "__main__": unittest.main(verbosity=2)
