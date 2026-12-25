#!/usr/bin/env python3
"""將診斷副本的新版 Xcode 專案轉成傳統 PBX；永不修改正式專案。"""
import argparse
import hashlib
import json
import pathlib
import re
import shutil


def read_config(path):
    # 上游使用 JSON 尾逗號；只在診斷副本讀取。
    return json.loads(re.sub(r',\s*([}\]])', r'\1', path.read_text()))


def serialize(value, level=0):
    """輸出 OpenStep property list；所有字串均引用以避免路徑與特殊字元歧義。"""
    tab = '\t' * level
    if isinstance(value, dict):
        return '{\n' + ''.join(f'{tab}\t{serialize(k)} = {serialize(v, level+1)};\n' for k, v in value.items()) + tab + '}'
    if isinstance(value, list):
        return '(\n' + ''.join(f'{tab}\t{serialize(v, level+1)},\n' for v in value) + tab + ')'
    if isinstance(value, int):
        return str(value)
    return json.dumps(value, ensure_ascii=False)


def generate(root, deployment):
    project = root / 'RecognizeMe.xcodeproj'
    marker = root / 'COMPILE_ONLY_DO_NOT_INSTALL.txt'
    if not marker.is_file():
        raise ValueError('只允許 prepare-source-probe.py 建立的診斷副本')
    config = read_config(project / 'project.xcproj')
    if any(f.get('path','').startswith(('Resources/Models', 'Models/AntiSpoofLiveness')) for f in config['files']):
        raise ValueError('診斷副本仍含正式模型資源引用')
    if any(not t['build-settings']['PRODUCT_BUNDLE_IDENTIFIER'].startswith('local.compileonly.') for t in config['targets']):
        raise ValueError('診斷 bundle ID 不符')
    if (project / 'project.pbxproj').exists():
        raise ValueError('禁止覆蓋既有 PBX')
    objects = {}
    def add(key, fields, explicit=None):
        # 同一份來源每次產出完全相同的 ID，利於差異審查。
        uid = explicit or hashlib.sha256(key.encode()).hexdigest()[:24].upper()
        if uid in objects:
            raise ValueError(f'重複 ID: {key}')
        objects[uid] = fields
        return uid

    def settings_for(raw, name):
        out = {}
        for key, value in raw.items():
            match = re.fullmatch(r'(.+)\[config=(.+)\]', key)
            if match:
                if match[2] == name:
                    out[match[1]] = value
            else:
                out[key] = value
        return out

    def configs(key, settings, overrides):
        ids = []
        for name in config['configurations']:
            s = settings_for(settings, name)
            s.update(overrides)
            ids.append(add(f'{key}:{name}', {'isa':'XCBuildConfiguration','name':name,'buildSettings':s}))
        return add(f'{key}:list', {'isa':'XCConfigurationList','buildConfigurations':ids,'defaultConfigurationIsVisible':0,'defaultConfigurationName':config['default-configuration']})

    # 從原有 lockfile 固定 Sparkle revision，避免每次診斷解析不同依賴版本。
    resolved = json.loads((project/'project.xcworkspace/xcshareddata/swiftpm/Package.resolved').read_text())
    pin = next(x for x in resolved['pins'] if x['identity'] == 'sparkle')
    if pin['state']['version'] != '2.10.1' or pin['location'] != config['packages'][0]['repository']:
        raise ValueError('Sparkle 來源或版本變更，請人工確認')
    package = add('package:sparkle', {'isa':'XCRemoteSwiftPackageReference','repositoryURL':pin['location'],'requirement':{'kind':'revision','revision':pin['state']['revision']}})
    membership = {t['name']:{'sources':[], 'resources':[]} for t in config['targets']}
    file_ids = {}
    skipped = []
    def register(path, targets, phase, kind):
        if not (root/path).exists():
            raise ValueError(f'缺少來源：{path}')
        if path not in file_ids:
            file_ids[path] = add('file:'+path, {'isa':'PBXFileReference','lastKnownFileType':kind,'path':path,'sourceTree':'SOURCE_ROOT'})
        for target in targets:
            if path in membership[target][phase]:
                raise ValueError(f'重複 target membership：{target}/{path}')
            membership[target][phase].append(path)

    for entry in config['files']:
        path = entry.get('path','')
        if entry.get('kind') == 'group':
            continue
        targets = entry['target-membership']
        if entry.get('kind') == 'folder':
            # 明確展開同步資料夾，保留 Swift 與已知資源；icon composer 不需要參與編譯診斷。
            base = root/path
            for p in sorted(base.rglob('*')):
                rel = p.relative_to(root).as_posix()
                parents = [x.suffix for x in p.relative_to(base).parents]
                if '.xcassets' in parents or '.icon' in parents:
                    continue
                if p.is_dir():
                    if p.suffix == '.xcassets':
                        register(rel, targets, 'resources', 'folder.assetcatalog')
                    elif p.suffix == '.icon':
                        skipped.append(rel)
                    continue
                kinds = {'.swift':('sources','sourcecode.swift'),'.xcstrings':('resources','text.json.xcstrings'),'.png':('resources','image.png'),'.icns':('resources','image.icns')}
                if p.suffix in kinds:
                    phase, kind = kinds[p.suffix]
                    register(rel, targets, phase, kind)
                else:
                    skipped.append(rel)
        else:
            if entry.get('type') != 'folder' or any(not t.endswith('/resources') for t in targets):
                raise ValueError(f'未知明確資源類型：{entry}')
            register(path, [t.split('/')[0] for t in targets], 'resources', 'folder')

    products=[]; target_ids=[]
    for t in config['targets']:
        name=t['name']; app=t['product-type']=='application'
        product_name='RecognizeMe.app' if app else 'RecognizeMe.prefPane'
        product = add('product:'+name, {'isa':'PBXFileReference','explicitFileType':'wrapper.application' if app else 'wrapper.cfbundle','path':product_name,'sourceTree':'BUILT_PRODUCTS_DIR','includeInIndex':0})
        products.append(product)
        deps=[]; frameworks=[]
        if t.get('package-product-members'):
            if [m['product-name'] for m in t['package-product-members']] != ['Sparkle']:
                raise ValueError('出現未知 package 產品')
            dep=add('sparkle-product:'+name, {'isa':'XCSwiftPackageProductDependency','package':package,'productName':'Sparkle'})
            deps.append(dep)
            frameworks.append(add('sparkle-build:'+name, {'isa':'PBXBuildFile','productRef':dep}))
        def phase(kind, paths):
            ids=[add(f'build:{name}:{kind}:{p}', {'isa':'PBXBuildFile','fileRef':file_ids[p]}) for p in paths]
            return add(f'phase:{name}:{kind}', {'isa':kind,'buildActionMask':2147483647,'files':ids,'runOnlyForDeploymentPostprocessing':0})
        phases=[phase('PBXSourcesBuildPhase',membership[name]['sources']),add('frameworks:'+name, {'isa':'PBXFrameworksBuildPhase','buildActionMask':2147483647,'files':frameworks,'runOnlyForDeploymentPostprocessing':0}),phase('PBXResourcesBuildPhase',membership[name]['resources'])]
        overrides={'MACOSX_DEPLOYMENT_TARGET':deployment,'ARCHS':'x86_64','ONLY_ACTIVE_ARCH':'NO','CODE_SIGNING_ALLOWED':'NO','SKIP_INSTALL':'YES'}
        if app:
            overrides['ASSETCATALOG_COMPILER_APPICON_NAME']='AppIcon'
        cl=configs('target:'+name,t['build-settings'],overrides)
        target_ids.append(add('target:'+name,{'isa':'PBXNativeTarget','name':name,'productName':'RecognizeMe','productReference':product,'productType':'com.apple.product-type.application' if app else 'com.apple.product-type.bundle','buildConfigurationList':cl,'buildPhases':phases,'buildRules':[],'dependencies':[],'packageProductDependencies':deps},t['id']))

    product_group=add('products',{'isa':'PBXGroup','children':products,'name':'Products','sourceTree':'<group>'})
    main_group=add('main',{'isa':'PBXGroup','children':list(file_ids.values())+[product_group],'sourceTree':'<group>'})
    pc=configs('project', config['build-settings'], {'MACOSX_DEPLOYMENT_TARGET':deployment,'ARCHS':'x86_64','ONLY_ACTIVE_ARCH':'NO','CODE_SIGNING_ALLOWED':'NO'})
    project_id=add('project', {'isa':'PBXProject','attributes':{'LastUpgradeCheck':'2600'},'buildConfigurationList':pc,'compatibilityVersion':'Xcode 14.0','developmentRegion':config['localizations']['development'],'hasScannedForEncodings':0,'knownRegions':config['localizations']['supported'],'mainGroup':main_group,'productRefGroup':product_group,'projectDirPath':'','projectRoot':'','targets':target_ids,'packageReferences':[package]})
    # 先存原版 JSON 到專案外；避免 Xcode 同時看到兩種專案格式。
    shutil.move(project/'project.xcproj',root/'source-project-diagnostic.json')
    result={'archiveVersion':1,'classes':{},'objectVersion':56,'objects':objects,'rootObject':project_id}
    output=project/'project.pbxproj'
    output.write_text('// !$*UTF8*$!\n'+serialize(result)+'\n')
    inventory={'deployment_target':deployment,'architecture':'x86_64','compile_only':True,'authentication_approved':False,'sparkle_revision':pin['state']['revision'],'membership':membership,'skipped':skipped,'object_count':len(objects),'project_sha256':hashlib.sha256(output.read_bytes()).hexdigest()}
    (root/'pbx-inventory.json').write_text(json.dumps(inventory,indent=2,ensure_ascii=False)+'\n')
    return inventory


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('root',type=pathlib.Path)
    parser.add_argument('deployment',choices=['12.0','15.0'])
    args=parser.parse_args()
    print(json.dumps(generate(args.root,args.deployment),ensure_ascii=False,indent=2))
