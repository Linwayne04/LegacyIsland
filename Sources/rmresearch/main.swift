import Foundation
import IslandCore
#if os(macOS)
import CoreML
import CryptoKit
import AVFoundation

// 此執行檔只有研究測試與唯讀硬體列舉，沒有 Keychain、密碼、登入項目或認證接口。
enum ResearchError: Error { case invalid(String) }
func require(_ condition: Bool, _ reason: String) throws {
    if !condition { throw ResearchError.invalid(reason) }
}
func sha(_ data: Data) -> String { SHA256.hash(data: data).map { String(format:"%02x",$0) }.joined() }
func fileSHA(_ url: URL) throws -> String {
    let file = try FileHandle(forReadingFrom: url); defer { try? file.close() }
    var h = SHA256()
    while let data = try file.read(upToCount: 1024*1024), !data.isEmpty { h.update(data: data) }
    return h.finalize().map { String(format:"%02x",$0) }.joined()
}
func publish(_ phase: ResearchEvent.Phase, _ progress: Double? = nil, enabled: Bool) {
    guard enabled, let data = try? JSONEncoder().encode(ResearchEvent(phase, progress:progress)),
          let payload = String(data:data, encoding:.utf8) else { return }
    DistributedNotificationCenter.default().postNotificationName(ResearchEvent.notification,
        object:nil, userInfo:["json":payload], deliverImmediately:true)
}
// 僅接受固定套件的三個普通檔案；複製到私有暫存目錄再驗證，避免執行未驗證的模型。
func stage(_ source: URL, _ destination: URL, _ kind: ResearchModel) throws {
    let fm = FileManager.default
    let keys: Set<URLResourceKey> = [.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey]
    let top = try source.resourceValues(forKeys:keys)
    try require(top.isDirectory == true && top.isSymbolicLink != true,"invalid package directory")
    var enumerationFailed = false
    guard let enumerator = fm.enumerator(at:source, includingPropertiesForKeys:Array(keys), options:[], errorHandler:{_,_ in enumerationFailed = true; return false}) else {
        throw ResearchError.invalid("cannot enumerate package")
    }
    var seen = Set<String>()
    for case let url as URL in enumerator {
        let values = try url.resourceValues(forKeys:keys)
        try require(values.isSymbolicLink != true,"symbolic link in package")
        if values.isDirectory == true { continue }
        try require(values.isRegularFile == true,"nonregular package entry")
        let relative = String(url.path.dropFirst(source.path.count + 1))
        guard let hash = kind.fileHashes[relative] else { throw ResearchError.invalid("unexpected package entry: \(relative)") }
        let dest = destination.appendingPathComponent(relative)
        try fm.createDirectory(at:dest.deletingLastPathComponent(),withIntermediateDirectories:true)
        try fm.copyItem(at:url,to:dest)
        let digest = try fileSHA(dest)
        try require(digest == hash,"model checksum mismatch: \(relative)")
        seen.insert(relative)
    }
    try require(!enumerationFailed && seen == Set(kind.fileHashes.keys),"incomplete model package")
}
func checkFeatures(_ descriptions: [String:MLFeatureDescription], _ shapes: [String:[Int]]) throws {
    try require(Set(descriptions.keys) == Set(shapes.keys),"unexpected model feature names")
    for (name,shape) in shapes {
        guard let c = descriptions[name]?.multiArrayConstraint else { throw ResearchError.invalid("missing multiarray constraint") }
        try require(c.shape.map(\.intValue) == shape && c.dataType == .float32,"feature shape/type mismatch: \(name)")
    }
}
// 使用多維索引讀寫，避免假定 Apple Runtime 的輸出 stride 一定連續。
func index(_ n: Int, shape:[Int]) -> [NSNumber] {
    var i=n; var result=[NSNumber](repeating:0,count:shape.count)
    for d in shape.indices.reversed() { result[d]=NSNumber(value:i % shape[d]); i /= shape[d] }
    return result
}
func makeInput(_ fixture: ResearchFixture, directory: URL) throws -> MLMultiArray {
    let data = try Data(contentsOf:directory.appendingPathComponent(fixture.input_file))
    let count = fixture.input_shape.reduce(1,*)
    try require(data.count == count*4 && sha(data) == fixture.input_sha256,"fixture checksum/length")
    let array = try MLMultiArray(shape:fixture.input_shape.map{NSNumber(value:$0)},dataType:.float32)
    let bytes = [UInt8](data)
    for i in 0..<count {
        let j=i*4
        let bits=UInt32(bytes[j]) | UInt32(bytes[j+1])<<8 | UInt32(bytes[j+2])<<16 | UInt32(bytes[j+3])<<24
        let value=Float(bitPattern:bits)
        try require(value.isFinite,"nonfinite input")
        array[index(i,shape:fixture.input_shape)]=NSNumber(value:value)
    }
    return array
}
func runModel(_ kind: ResearchModel, source: URL, work: URL, fixtureDir: URL,
              fixtures:[ResearchFixture], done:inout Int, events:Bool) throws -> [[String:Any]] {
    let staged=work.appendingPathComponent(kind.packageName,isDirectory:true)
    try stage(source,staged,kind)
    let started=ProcessInfo.processInfo.systemUptime
    let compiled=try MLModel.compileModel(at:staged)
    defer { try? FileManager.default.removeItem(at:compiled) }
    let cfg=MLModelConfiguration(); cfg.computeUnits = .cpuOnly
    let model=try MLModel(contentsOf:compiled,configuration:cfg)
    let startupMS=(ProcessInfo.processInfo.systemUptime-started)*1000
    try checkFeatures(model.modelDescription.inputDescriptionsByName,["facecrop":kind.inputShape])
    try checkFeatures(model.modelDescription.outputDescriptionsByName,kind.outputShapes)
    var rows:[[String:Any]]=[]
    // 每次僅保留一個模型；完成其八組測試後才載入下一個，降低尖峰記憶體。
    for fixture in fixtures {
        let array=try makeInput(fixture,directory:fixtureDir)
        let features=try MLDictionaryFeatureProvider(dictionary:["facecrop":MLFeatureValue(multiArray:array)])
        let t=ProcessInfo.processInfo.systemUptime
        let output=try model.prediction(from:features)
        let ms=(ProcessInfo.processInfo.systemUptime-t)*1000
        for name in fixture.outputs.keys.sorted() {
            guard let expected=fixture.outputs[name], let a=output.featureValue(for:name)?.multiArrayValue else { throw ResearchError.invalid("missing output") }
            try require(a.shape.map(\.intValue)==expected.shape && a.dataType == .float32 && a.count==expected.values.count,"output contract")
            let actual=(0..<a.count).map{a[index($0,shape:expected.shape)].floatValue}
            guard let comparison=ResearchComparison.compare(actual,expected.values) else { throw ResearchError.invalid("invalid output") }
            var row:[String:Any]=["model":kind.rawValue,"case":fixture.case,"output":name,"max_abs":comparison.maxAbs,
                "passed":comparison.passed,"cpu_ms":ms,"startup_ms":startupMS]
            if let cosine=comparison.cosine { row["cosine"]=cosine }
            rows.append(row)
        }
        done += 1; publish(.running,Double(done)/16,enabled:events)
    }
    return rows
}
func json(_ object:[String:Any]) throws {
    print(String(decoding:try JSONSerialization.data(withJSONObject:object,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self))
}
func run() throws -> Bool {
    let args=CommandLine.arguments
    // 只列舉裝置種類和數量；不開啟攝影機、不申請權限、不將裝置判定為可信。
    if args.count==2 && args[1]=="camera-inventory" {
        let types: [AVCaptureDevice.DeviceType]
        // Xcode 14.2 的 SDK 尚無 external；執行期 availability 無法補足編譯期符號。
        #if compiler(>=5.9)
        if #available(macOS 14.0, *) { types = [.builtInWideAngleCamera,.external] }
        else { types = [.builtInWideAngleCamera,.externalUnknown] }
        #else
        types = [.builtInWideAngleCamera,.externalUnknown]
        #endif
        let discovery=AVCaptureDevice.DiscoverySession(deviceTypes:types,mediaType:.video,position:.unspecified)
        let cameras=discovery.devices.map{["device_type":$0.deviceType.rawValue,"connected":$0.isConnected] as [String:Any]}
        try json(["devices":cameras,"authorization_status":AVCaptureDevice.authorizationStatus(for:.video).rawValue,
            "source_trust_verified":false,"capture_started":false,"authentication_approved":false]); return true
    }
    try require((args.count==5 || (args.count==6 && args[5]=="--island")) && args[1]=="validate",
        "usage: rmresearch validate FACE.mlpackage ANTI.mlpackage FIXTURES [--island] | camera-inventory")
    let events=args.count==6
    let dir=URL(fileURLWithPath:args[4],isDirectory:true).standardizedFileURL
    let data=try Data(contentsOf:dir.appendingPathComponent("manifest.json"))
    try require(sha(data)==ResearchManifest.sha256,"fixture manifest hash mismatch")
    let manifest=try JSONDecoder().decode(ResearchManifest.self,from:data)
    try require(manifest.isValid,"invalid fixture manifest")
    let work=FileManager.default.temporaryDirectory.appendingPathComponent("rmresearch-"+UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:work,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
    defer { try? FileManager.default.removeItem(at:work) }
    publish(.preparing,enabled:events)
    do {
        var rows:[[String:Any]]=[]; var done=0
        for (kind,path) in [(ResearchModel.face,args[2]),(.anti,args[3])] {
            publish(.preparing,Double(done)/16,enabled:events)
            rows += try autoreleasepool { try runModel(kind,source:URL(fileURLWithPath:path).standardizedFileURL,work:work,
                fixtureDir:dir,fixtures:manifest.cases.filter{$0.model==kind},done:&done,events:events) }
        }
        let passed=done==16 && rows.count==40 && rows.allSatisfy{$0["passed"] as? Bool == true}
        try json(["passed":passed,"native_prediction_executed":true,"authentication_approved":false,
            "synthetic_only":true,"os":ProcessInfo.processInfo.operatingSystemVersionString,"outputs":rows])
        publish(passed ? .completed : .failed,1,enabled:events)
        return passed
    } catch { publish(.failed,enabled:events); throw error }
}
do { exit(try run() ? 0 : 1) } catch { fputs("Research error: \(error)\n",stderr); exit(2) }
#else
// Linux 只能編譯共用契約和測試；禁止輸出偽造的 Core ML 原生測試結果。
fputs("rmresearch requires macOS 12 or later and Apple Core ML.\n",stderr)
exit(2)
#endif
