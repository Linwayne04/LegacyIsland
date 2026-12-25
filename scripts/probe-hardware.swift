// macOS SDK 診斷工具：不開啟攝影機、不讀取鑰匙圈、不作認證。
import AVFoundation
import CoreML
import Foundation

print("System: \(ProcessInfo.processInfo.operatingSystemVersionString)")
print("Camera permission: \(AVCaptureDevice.authorizationStatus(for: .video).rawValue)")
for device in AVCaptureDevice.devices(for: .video) {
    print("Camera: \(device.localizedName) | manufacturer: \(device.manufacturer) | connected: \(device.isConnected)")
}
// 只測模型載入及其輸入輸出介面；不使用合成臉部判斷準確率。
for path in CommandLine.arguments.dropFirst() {
    do {
        let url = URL(fileURLWithPath: path)
        let compiled = url.pathExtension == "mlmodelc" ? url : try MLModel.compileModel(at: url)
        let configuration = MLModelConfiguration(); configuration.computeUnits = .cpuOnly
        let model = try MLModel(contentsOf: compiled, configuration: configuration)
        print("Loaded: \(url.lastPathComponent)")
        print("Inputs: \(model.modelDescription.inputDescriptionsByName)")
        print("Outputs: \(model.modelDescription.outputDescriptionsByName)")
    } catch { print("Model failed: \(error)"); exit(1) }
}
