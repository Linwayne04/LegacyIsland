// macOS 12 研究用 CPU-only 原生推論驗收工具。
// 僅讀取合成測試向量及候選模型；不涉及登入、攝影機或認證。
import Foundation
import CoreML

struct FixtureOutput: Decodable {
    let shape: [Int]
    let values: [Float]
}
struct FixtureCase: Decodable {
    let model: String
    let `case`: String
    let input_file: String
    let input_shape: [Int]
    let outputs: [String: FixtureOutput]
}
struct Manifest: Decodable { let cases: [FixtureCase] }

enum ProbeError: Error {
    case invalid(String)
}

func loadModel(_ url: URL) throws -> MLModel {
    let cfg = MLModelConfiguration()
    cfg.computeUnits = .cpuOnly
    let compiled = try MLModel.compileModel(at: url)
    return try MLModel(contentsOf: compiled, configuration: cfg)
}

func run() throws {
    let args = CommandLine.arguments
    guard args.count == 4 else {
        throw ProbeError.invalid("usage: NativeProbe face.mlpackage anti.mlpackage fixtures")
    }
    let dir = URL(fileURLWithPath: args[3], isDirectory: true)
    let manifest = try JSONDecoder().decode(Manifest.self,
        from: Data(contentsOf: dir.appendingPathComponent("manifest.json")))
    let models = [
        "FacePrintArcFace": try loadModel(URL(fileURLWithPath: args[1])),
        "AntiSpoofLiveness": try loadModel(URL(fileURLWithPath: args[2]))
    ]
    var rows: [[String: Any]] = []
    var passed = true
    for item in manifest.cases {
        guard let model = models[item.model] else { throw ProbeError.invalid("unknown model") }
        let data = try Data(contentsOf: dir.appendingPathComponent(item.input_file))
        let count = item.input_shape.reduce(1, *)
        guard data.count == count * 4 else { throw ProbeError.invalid("input length") }
        // Intel macOS 是 little-endian；逐位元組組裝，避免未對齊指標。
        let bytes = [UInt8](data)
        let input = try MLMultiArray(shape: item.input_shape.map { NSNumber(value: $0) }, dataType: .float32)
        for i in 0..<count {
            let j = i * 4
            let bits = UInt32(bytes[j]) | (UInt32(bytes[j+1]) << 8)
                | (UInt32(bytes[j+2]) << 16) | (UInt32(bytes[j+3]) << 24)
            input[i] = NSNumber(value: Float(bitPattern: bits))
        }
        let features = try MLDictionaryFeatureProvider(dictionary: ["facecrop": MLFeatureValue(multiArray: input)])
        let start = ProcessInfo.processInfo.systemUptime
        let output = try model.prediction(from: features)
        let ms = (ProcessInfo.processInfo.systemUptime - start) * 1000
        for (name, expected) in item.outputs {
            guard let a = output.featureValue(for: name)?.multiArrayValue,
                  a.shape.map({$0.intValue}) == expected.shape,
                  a.dataType == .float32,
                  a.count == expected.values.count else { throw ProbeError.invalid("output contract: \(name)") }
            var maxAbs = 0.0
            var dot = 0.0
            var aa = 0.0
            var bb = 0.0
            var close = true
            for i in 0..<a.count {
                let x = a[i].doubleValue, y = Double(expected.values[i])
                guard x.isFinite && y.isFinite else { throw ProbeError.invalid("nonfinite output") }
                let err = abs(x-y)
                maxAbs = max(maxAbs, err)
                // 初步工程容許誤差，並非辨識門檻或安全認證。
                close = close && err <= 0.0005 + 0.001 * abs(y)
                dot += x*y; aa += x*x; bb += y*y
            }
            var row: [String: Any] = ["model":item.model, "case":item.case, "output":name,
                "max_abs":maxAbs, "cpu_ms":ms, "within_tolerance":close]
            if a.count > 1 && aa > 0 && bb > 0 {
                let cos = dot / sqrt(aa*bb)
                row["cosine"] = cos
                close = close && cos >= 0.9999
                row["within_tolerance"] = close
            }
            passed = passed && close
            rows.append(row)
        }
    }
    let result: [String: Any] = ["native_prediction_executed":true,
        "authentication_approved":false, "os":ProcessInfo.processInfo.operatingSystemVersionString,
        "passed":passed, "outputs":rows]
    let json = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: json, as: UTF8.self))
    if !passed { exit(1) }
}
do { try run() } catch {
    fputs("NativeProbe error: \(error)\n", stderr)
    exit(2)
}
