#!/usr/bin/env python3
"""集中 Mac 編譯診斷；不啟動、不安裝任何產物，臨時建置副本退出後清除。"""
import argparse
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def errors_from(log):
    # 收集 Swift/Clang 與 xcodebuild 診斷；保留原始 log 供複核。
    pattern = re.compile(r'(?:^|:\s*)(?:fatal error|error):\s*(.+)', re.I)
    return list(dict.fromkeys(line.strip() for line in log.splitlines()
                              if pattern.search(line)))


def plan(root, work, core_only=False):
    # 三個獨立產品、純 UI 預覽，以及兩個 deployment target 的上游診斷。
    result = []
    for name in ('LegacyIsland', 'islandctl', 'rmresearch'):
        result.append((name, ['swift', 'build', '--arch', 'x86_64', '--scratch-path', str(work/'swift-build'), '--product', name]))
    # 舊版工具鏈優先驗證三個獨立產品，避免上游依賴解析干擾。
    if core_only:
        return result
    result.append(('EnrollmentRingPreview', ['bash', 'scripts/build-ring-preview.sh', 'x86_64', str(work/'ring-preview')]))
    for version in ('12.0', '15.0'):
        result.append((f'RecognizeMe-{version}', ['bash', 'scripts/compile-recognizeme-source.sh', str(root/'Upstream/RecognizeMe'), version, 'pbx']))
    return result


def run_step(name, command, cwd, output):
    path = output / (name + '.log')
    print(f'[{name}]', flush=True)
    with path.open('w', encoding='utf-8') as log:
        log.write('$ ' + ' '.join(command) + '\n'); log.flush()
        try:
            rc = subprocess.run(command, cwd=cwd, stdout=log, stderr=subprocess.STDOUT,
                                env={**os.environ, 'MACOSX_DEPLOYMENT_TARGET': '12.0'}, check=False).returncode
        except OSError as exc:
            log.write(str(exc) + '\n'); rc = 127
    return {'name':name, 'exit_code':rc, 'log':path.name, 'diagnostics':errors_from(path.read_text(errors='replace'))}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, help='新診斷資料夾，不覆蓋既有結果')
    parser.add_argument('--core-only', action='store_true', help='只檢查 LegacyIsland、islandctl、rmresearch')
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    report = {'host':platform.system(), 'architecture':platform.machine(), 'authentication_approved':False,
              'native_prediction_executed':False, 'sdk_build_attempted':False, 'core_only':args.core_only, 'steps':[]}
    if platform.system() != 'Darwin':
        report['blocker'] = 'macOS / Apple SDK required'
        (output/'summary.json').write_text(json.dumps(report, indent=2))
        print(report['blocker']); return 2
    for name, cmd in [('xcode-version',['xcodebuild','-version']), ('sdk-list',['xcodebuild','-showsdks']), ('swift-version',['xcrun','swiftc','--version'])]:
        report['steps'].append(run_step(name,cmd,ROOT,output))
    if any(step['exit_code'] for step in report['steps']):
        report['blocker'] = 'toolchain preflight failed'
    else:
        with tempfile.TemporaryDirectory(prefix='legacyisland-native-') as tmp:
            work = Path(tmp); root = work/'source'
            # 不複製大型權重、歷史報告或任何建置產物；避免診斷修改正式工作區。
            shutil.copytree(ROOT, root, ignore=shutil.ignore_patterns('.build','.git','dist','.swiftpm','reports','__pycache__','*.mlpackage','*.safetensors','*.pt','.model-venv'))
            report['sdk_build_attempted'] = True
            for name, cmd in plan(root,work,args.core_only):
                report['steps'].append(run_step(name,cmd,root,output))
            if (root/'reports').exists():
                shutil.copytree(root/'reports', output/'recognizeme-detail')
    (output/'summary.json').write_text(json.dumps(report, indent=2, ensure_ascii=False))
    return 1 if report.get('blocker') or any(step['exit_code'] for step in report['steps']) else 0


if __name__ == '__main__':
    raise SystemExit(main())
