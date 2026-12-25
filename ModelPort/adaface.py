"""研究用 AdaFace IR50：依使用者提供之 CVLFace 架構與原版 MIL 輸入輸出契約重建。
不提供登入或認證功能。權重僅從 safetensors 載入，且不容許缺漏鍵。
"""
from pathlib import Path
import hashlib
import torch
from torch import nn
from safetensors.torch import load_file

class IRBlock(nn.Module):
    def __init__(self, cin, cout, stride):
        super().__init__()
        # IR-50 殘差分支及捷徑，名稱對應上游 state_dict。
        self.shortcut_layer = nn.MaxPool2d(1, stride) if cin == cout else nn.Sequential(
            nn.Conv2d(cin, cout, 1, stride, bias=False), nn.BatchNorm2d(cout))
        self.res_layer = nn.Sequential(nn.BatchNorm2d(cin), nn.Conv2d(cin, cout, 3, padding=1, bias=False),
            nn.BatchNorm2d(cout), nn.PReLU(cout), nn.Conv2d(cout, cout, 3, stride, 1, bias=False), nn.BatchNorm2d(cout))
    def forward(self, x):
        return self.res_layer(x) + self.shortcut_layer(x)

class IR50(nn.Module):
    def __init__(self):
        super().__init__()
        self.input_layer = nn.Sequential(nn.Conv2d(3, 64, 3, padding=1, bias=False), nn.BatchNorm2d(64), nn.PReLU(64))
        layers = []
        cin = 64
        for cout, count in [(64,3), (128,4), (256,14), (512,3)]:
            for i in range(count):
                layers.append(IRBlock(cin, cout, 2 if i == 0 else 1))
                cin = cout
        self.body = nn.Sequential(*layers)
        self.output_layer = nn.Sequential(nn.BatchNorm2d(512), nn.Dropout(.4), nn.Flatten(), nn.Linear(512*7*7, 512), nn.BatchNorm1d(512, affine=False))
    def forward(self, x):
        return self.output_layer(self.body(self.input_layer(x)))

class FacePrint(nn.Module):
    def __init__(self, backbone):
        super().__init__()
        self.backbone = backbone
    def forward(self, facecrop):
        # 原版 MIL：灰階 0..255、平鋪三通道、[-1,1] 正規化。
        x = ((facecrop * (1.0/255.0) - 0.5) * 2.0).repeat(1,3,1,1)
        raw = self.backbone(x)
        # 原版實際輸出是 norm/25 後限制 0..1.5，不是未縮放 norm。
        norm = (raw.square().sum(dim=1, keepdim=True) + 1e-7).sqrt()
        return raw / norm.clamp_min(1e-4), (norm / 25.0).clamp(0,1.5)

def sha256(path):
    with Path(path).open('rb') as f:
        return hashlib.file_digest(f,'sha256').hexdigest()

def load(weights):
    net = IR50()
    state = load_file(str(weights), device='cpu')
    prefix = 'model.net.'
    if any(not k.startswith(prefix) for k in state):
        raise ValueError('unexpected tensor key prefix')
    state = {k[len(prefix):]: v for k,v in state.items()}
    # strict=True 以確保無隨機初始化的殘留權重。
    net.load_state_dict(state, strict=True)
    if any(not torch.isfinite(v).all().item() for v in net.state_dict().values()):
        raise ValueError('nonfinite model parameters')
    return FacePrint(net).eval(), len(state)
