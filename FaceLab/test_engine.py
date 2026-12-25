"""離線測試比對數學及拒絕條件；不宣稱模型或相機已驗證。"""
import unittest
import numpy as np
from engine import normalize, SessionMatcher

class MatchTests(unittest.TestCase):
    def setUp(self):
        self.a=np.zeros(128,dtype=np.float32); self.a[0]=1
        self.b=np.zeros(128,dtype=np.float32); self.b[1]=1
    def test_normalization(self): self.assertAlmostEqual(float(np.linalg.norm(normalize(self.a*4))),1)
    def test_invalid_vectors(self):
        for v in [np.zeros(128), np.ones(127), np.full(128,np.nan)]:
            with self.assertRaises(ValueError): normalize(v)
    def test_enrollment_bounds(self):
        m=SessionMatcher(); self.assertTrue(m.enroll(self.a)); self.assertFalse(m.enroll(self.b))
        for _ in range(4): self.assertTrue(m.enroll(self.a))
        self.assertFalse(m.enroll(self.a))
    def test_match_requires_samples_and_streak(self):
        m=SessionMatcher(); self.assertFalse(m.observe(self.a))
        for _ in range(5): m.enroll(self.a)
        self.assertFalse(m.observe(self.a+.01*self.b)); self.assertFalse(m.observe(self.a+.02*self.b)); self.assertTrue(m.observe(self.a+.03*self.b))
    def test_mismatch_resets(self):
        m=SessionMatcher()
        for _ in range(5): m.enroll(self.a)
        m.observe(self.a); self.assertFalse(m.observe(self.b)); self.assertEqual(m.streak,0)
    def test_identical_and_missing_frame(self):
        m=SessionMatcher()
        for _ in range(5): m.enroll(self.a)
        m.observe(self.a); self.assertFalse(m.observe(self.a)); self.assertEqual(m.streak,0)
        self.assertFalse(m.observe(None)); m.clear(); self.assertEqual(len(m.samples),0)
if __name__=='__main__': unittest.main()
