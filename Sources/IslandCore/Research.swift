import Foundation

// 研究事件採獨立通道，避免覆蓋正式辨識活動；固定字串不含分數、特徵或認證權限。
public struct ResearchEvent: Codable, Equatable {
    public enum Phase: String, Codable { case preparing, running, completed, failed, stopped }
    public let version: Int
    public let phase: Phase
    public let progress: Double?
    public init(_ phase: Phase, progress: Double? = nil) { version = 1; self.phase = phase; self.progress = progress }
    public static let notification = Notification.Name("local.legacyisland.research.v1")
    public static let activityID = "research:external"
    public var isValid: Bool {
        version == 1 && (progress.map { $0.isFinite && (0...1).contains($0) } ?? true)
    }
    public var activity: Activity? {
        guard isValid, phase != .stopped else { return nil }
        let title: String
        switch phase {
        case .preparing: title = "研究模型準備中"
        case .running: title = "研究模型數值驗證"
        case .completed: title = "研究測試完成"
        case .failed: title = "研究測試未通過"
        case .stopped: return nil
        }
        return Activity(id: Self.activityID, kind: .research, title: title,
                        detail: "外部研究事件 · 無登入認證功能", progress: progress,
                        ttl: phase == .completed || phase == .failed ? 8 : 120)
    }
}

// 固定模型及測試向量契約。僅對合成資料使用，不能作為人臉辨識或活體門檻。
public enum ResearchModel: String, CaseIterable, Codable {
    case face = "FacePrintArcFace", anti = "AntiSpoofLiveness"
    public var packageName: String { rawValue + "-Research-v2.mlpackage" }
    public var inputShape: [Int] { self == .face ? [1,1,112,112] : [1,1,384,384] }
    public var outputShapes: [String: [Int]] {
        self == .face ? ["faceprint":[1,512], "confidence":[1,1]] :
        ["liveness_score":[1,1], "embedding":[1,256], "log_cosine":[1,1]]
    }
    // SHA-256 來自本輪直接讀取兩套 v2 ZIP；固定至實際套件的三個檔案。
    public var fileHashes: [String: String] {
        let root = "Data/com.apple.CoreML/"
        switch self {
        case .face: return [
            "Manifest.json":"b61668c1a39eb5b107c57ba98cc123e9152a68d3d6912092a752d7d70174e620",
            root+"model.mlmodel":"598193bd9f1d4b39a78d6487e6766d3cd6319ae6bfe364547e15b3a9f00c2a84",
            root+"weights/weight.bin":"188f9d37737bc4a6acd9c84658b07883dababaa9d35104ff0c61db0ffa181046"]
        case .anti: return [
            "Manifest.json":"2be672c4a954bc9c7e2880d82d435e364b1935881c135154806eacbc15ec3f82",
            root+"model.mlmodel":"f116355aa49135765a57a0eb7b0f4c93389018bb139ef9e5d9ff4bacc0c816c9",
            root+"weights/weight.bin":"0c33a0041582bf03bfd9c71192260bc6a593ac67679abff0a42114e122c4eb13"]
        }
    }
}

public struct ResearchFixtureOutput: Decodable {
    public let shape: [Int]
    public let values: [Float]
}
public struct ResearchFixture: Decodable {
    public let model: ResearchModel
    public let `case`: String
    public let input_file: String
    public let input_shape: [Int]
    public let input_sha256: String
    public let outputs: [String: ResearchFixtureOutput]
    public var isValid: Bool {
        Self.cases.contains(`case`) && input_file == model.rawValue + "__" + `case` + ".f32" &&
        input_shape == model.inputShape && input_sha256.count == 64 &&
        input_sha256.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } &&
        Set(outputs.keys) == Set(model.outputShapes.keys) && outputs.allSatisfy { key, output in
            output.shape == model.outputShapes[key] && output.values.count == output.shape.reduce(1, *) && output.values.allSatisfy(\.isFinite)
        }
    }
    public static let cases: Set<String> = ["zero","mid","gradient","noise","white","checker","low_gradient","center_square"]
}
public struct ResearchManifest: Decodable {
    public static let sha256 = "1788f3becdc466f7f407bf487d373e9d7883cbcb268b268e052c037eec2162cd"
    public let cases: [ResearchFixture]
    // 不允許重複測試、缺漏模型或只執行部分成功案例。
    public var isValid: Bool {
        cases.count == 16 && cases.allSatisfy(\.isValid) && ResearchModel.allCases.allSatisfy { model in
            let subset = cases.filter { $0.model == model }
            return subset.count == 8 && Set(subset.map(\.`case`)) == ResearchFixture.cases
        }
    }
}

public struct ResearchComparison: Codable, Equatable {
    public let maxAbs: Double
    public let cosine: Double?
    public let passed: Bool
    // 門檻沿用 Stage 4 原生探針，只評估數值一致性，零向量不接受為特徵。
    public static func compare(_ actual: [Float], _ expected: [Float]) -> Self? {
        guard !actual.isEmpty, actual.count == expected.count,
              actual.allSatisfy(\.isFinite), expected.allSatisfy(\.isFinite) else { return nil }
        var maxAbs = 0.0, dot = 0.0, aa = 0.0, bb = 0.0
        var passed = true
        for (a,b) in zip(actual,expected) {
            let x = Double(a), y = Double(b), error = abs(x-y)
            maxAbs = max(maxAbs,error); dot += x*y; aa += x*x; bb += y*y
            passed = passed && error <= 0.0005 + 0.001 * abs(y)
        }
        var cosine: Double? = nil
        if actual.count > 1 {
            guard aa > 0, bb > 0 else { return Self(maxAbs:maxAbs, cosine:nil, passed:false) }
            let value = dot / sqrt(aa*bb)
            cosine = value
            passed = passed && value >= 0.9999
        }
        return Self(maxAbs:maxAbs, cosine:cosine, passed:passed)
    }
}
