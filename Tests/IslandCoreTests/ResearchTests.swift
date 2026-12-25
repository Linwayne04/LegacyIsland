import XCTest
@testable import IslandCore
final class ResearchTests: XCTestCase {
    // 研究活動固定文案、獨立 ID，不能被誤認為登入成功。
    func testResearchEventIsolation() {
        let event = ResearchEvent(.completed,progress:1)
        XCTAssertNotEqual(event.activity?.id, FaceEvent(phase:.candidate).activity?.id)
        XCTAssertTrue(event.activity?.detail.contains("無登入認證功能") == true)
        XCTAssertNil(ResearchEvent(.stopped).activity)
        XCTAssertFalse(ResearchEvent(.running,progress: .nan).isValid)
        XCTAssertFalse(ResearchEvent(.running,progress: 1.01).isValid)
    }
    func testInvalidResearchVersionAndPhase() throws {
        let event = try JSONDecoder().decode(ResearchEvent.self,from:Data(#"{"version":2,"phase":"completed"}"#.utf8))
        XCTAssertNil(event.activity)
        XCTAssertThrowsError(try JSONDecoder().decode(ResearchEvent.self,from:Data(#"{"version":1,"phase":"unlock"}"#.utf8)))
    }
    func testNumericGate() {
        XCTAssertEqual(ResearchComparison.compare([0.1,0.2],[0.1,0.2])?.passed,true)
        XCTAssertEqual(ResearchComparison.compare([0.3,0.2],[0.1,0.2])?.passed,false)
        XCTAssertEqual(ResearchComparison.compare([0,0],[0,0])?.passed,false)
        XCTAssertNil(ResearchComparison.compare([.nan],[0]))
        XCTAssertNil(ResearchComparison.compare([1],[1,2]))
        XCTAssertEqual(ResearchComparison.compare([0],[0])?.passed,true)
    }
    func testActualManifest() throws {
        // 使用交付的 Stage 4 固定向量，而非臨時捏造的資料。
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf:root.appendingPathComponent("ModelPort/Stage4/fixtures/manifest.json"))
        let manifest = try JSONDecoder().decode(ResearchManifest.self,from:data)
        XCTAssertTrue(manifest.isValid)
        XCTAssertEqual(manifest.cases.reduce(0){$0+$1.outputs.count},40)
    }
    func testModelPins() {
        for model in ResearchModel.allCases {
            XCTAssertEqual(model.fileHashes.count,3)
            XCTAssertTrue(model.fileHashes.values.allSatisfy{$0.count==64})
        }
    }
    func testResearchAndFaceActivityCoexist() {
        var store = ActivityStore()
        XCTAssertTrue(store.submit(FaceEvent(phase:.scanning).activity!,now:0))
        XCTAssertTrue(store.submit(ResearchEvent(.running,progress:0.5).activity!,now:1))
        XCTAssertEqual(store.current(now:1)?.id,"face:external")
        store.remove("face:external")
        XCTAssertEqual(store.current(now:1)?.id,ResearchEvent.activityID)
    }
}
