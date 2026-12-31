import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import SwiftUI

struct SettingsView: View {
    @State var config: AppConfig
    let onSave: (AppConfig) -> Void

    @State private var axGranted = AXIsProcessTrusted()
    @State private var screenGranted = CGPreflightScreenCaptureAccess()
    @State private var micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("模型预设")
                .font(.headline)
            HStack(spacing: 8) {
                ForEach(ConfigStore.presets) { preset in
                    Button(preset.title) {
                        config.apiBase = preset.apiBase
                        config.model = preset.model
                        config.coordMode = preset.coordMode
                    }
                    .buttonStyle(.bordered)
                }
            }

            Form {
                TextField("接口地址", text: $config.apiBase)
                TextField("模型", text: $config.model)
                SecureField("API 密钥", text: $config.apiKey)
                Picker("坐标系", selection: $config.coordMode) {
                    Text("自动").tag("auto")
                    Text("原图像素").tag("pixel")
                    Text("千分比").tag("norm1000")
                }
                .pickerStyle(.segmented)
                TextField("隐私黑名单", text: $config.privacyApps)
                Toggle("模拟模式", isOn: $config.mockMode)
            }
            .formStyle(.grouped)

            Text("系统权限")
                .font(.headline)
            VStack(spacing: 6) {
                permissionRow(title: "辅助功能", granted: axGranted, url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                permissionRow(title: "屏幕录制", granted: screenGranted, url: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
                permissionRow(title: "麦克风", granted: micGranted, url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
            }

            HStack {
                Button("刷新权限") {
                    axGranted = AXIsProcessTrusted()
                    screenGranted = CGPreflightScreenCaptureAccess()
                    micGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
                }
                Spacer()
                Button("保存并重启") {
                    onSave(config)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 460)
    }

    private func permissionRow(title: String, granted: Bool, url: String) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
            Text(title)
            Spacer()
            Text(granted ? "已授权" : "未授权")
                .foregroundStyle(.secondary)
            Button("前往设置") {
                if let u = URL(string: url) { NSWorkspace.shared.open(u) }
            }
            .controlSize(.small)
        }
    }
}
