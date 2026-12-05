import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import UniformTypeIdentifiers

/// 条码/二维码生成器。
/// 用系统 CoreImage 本地生成（零第三方依赖、无需联网）：
///   - 二维码：CIQRCodeGenerator
///   - 条形码：CICode128BarcodeGenerator（Code 128，通用，支持数字+大小写字母+符号）
struct BarcodeGeneratorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var inputText: String = ""
    @State private var selectedType: CodeType = .qr
    @State private var copiedHint = false
    @State private var savedHint = false

    /// 生成的码类型
    private enum CodeType: String, CaseIterable, Identifiable {
        case qr
        case barcode

        var id: String { rawValue }

        var title: String {
            switch self {
            case .qr: return "二维码"
            case .barcode: return "条形码"
            }
        }

        var icon: String {
            switch self {
            case .qr: return "qrcode"
            case .barcode: return "barcode"
            }
        }
    }

    init(initialText: String = "", initialType: String = "qr") {
        _inputText = State(initialValue: initialText)
        _selectedType = State(initialValue: initialType == "barcode" ? .barcode : .qr)
    }

    var body: some View {
        VStack(spacing: 16) {
            // 标题
            HStack {
                Text("条码 / 二维码生成")
                    .font(.title3.bold())
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Label("关闭", systemImage: "xmark")
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                .help("关闭条码生成窗口")
            }

            // 输入框
            VStack(alignment: .leading, spacing: 6) {
                Text("输入内容")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("输入文字、网址或数字…", text: $inputText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 14))
                    .onChange(of: inputText) { _ in
                        copiedHint = false
                        savedHint = false
                    }
            }

            // 类型切换
            Picker("码类型", selection: $selectedType) {
                ForEach(CodeType.allCases) { type in
                    Label(type.title, systemImage: type.icon).tag(type)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: selectedType) { _ in
                copiedHint = false
                savedHint = false
            }

            // 预览区
            previewArea

            // 操作按钮
            HStack(spacing: 12) {
                Button(action: copyToClipboard) {
                    Label("复制到剪贴板", systemImage: "doc.on.doc")
                }
                .disabled(!canGenerate)

                Button(action: saveAsPNG) {
                    Label("保存为 PNG", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canGenerate)
            }

            // 提示
            if copiedHint {
                Label("已复制到剪贴板", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else if savedHint {
                Label("已保存", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else if inputText.isEmpty {
                Text("输入内容后自动生成预览")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 420, height: 460)
    }

    // MARK: - 预览

    @ViewBuilder
    private var previewArea: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .quaternarySystemFill))

            if let image = generatedImage {
                Image(nsImage: image)
                    .interpolation(.none)  // 保持码边缘锐利，避免缩放模糊
                    .resizable()
                    .scaledToFit()
                    .padding(20)
            } else if inputText.isEmpty {
                Image(systemName: selectedType.icon)
                    .font(.system(size: 60))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 220)
    }

    // MARK: - 生成逻辑

    private var canGenerate: Bool {
        !inputText.isEmpty && generatedImage != nil
    }

    private var errorMessage: String {
        guard !inputText.isEmpty else { return "" }
        if selectedType == .barcode {
            return "无法编码的内容（Code 128 不支持某些字符）"
        }
        return "生成失败"
    }

    /// 根据当前输入和类型生成 NSImage。
    private var generatedImage: NSImage? {
        guard !inputText.isEmpty else { return nil }
        switch selectedType {
        case .qr: return QRCodeGenerator.image(from: inputText, size: 480)
        case .barcode: return BarcodeGenerator.code128(from: inputText, size: 480)
        }
    }

    private func copyToClipboard() {
        guard let image = generatedImage else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([image])
        copiedHint = true
        savedHint = false
    }

    private func saveAsPNG() {
        guard let image = generatedImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = defaultFileName
        panel.canCreateDirectories = true

        panel.begin { response in
            if response == .OK, let url = panel.url {
                do {
                    try pngData.write(to: url)
                    copiedHint = false
                    savedHint = true
                } catch {
                    // 保存失败：静默忽略，UI 不闪提示
                }
            }
        }
    }

    private var defaultFileName: String {
        switch selectedType {
        case .qr: return "二维码.png"
        case .barcode: return "条形码.png"
        }
    }
}

// MARK: - 二维码生成

private enum QRCodeGenerator {
    static func image(from text: String, size: CGFloat) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"  // 中等纠错，兼顾容量与容错

        guard let output = filter.outputImage else { return nil }
        return scaledImage(output, to: size)
    }
}

// MARK: - 条形码生成（Code 128）

private enum BarcodeGenerator {
    static func code128(from text: String, size: CGFloat) -> NSImage? {
        let filter = CIFilter.code128BarcodeGenerator()
        filter.message = Data(text.utf8)
        // 关闭静音区（quiet space），便于展示时统一留白
        filter.quietSpace = 0

        guard let output = filter.outputImage else { return nil }
        return scaledImage(output, to: size)
    }
}

// MARK: - 通用缩放（把低分辨率 CIImage 放大到目标尺寸，保持锐利）

private func scaledImage(_ ciImage: CIImage, to size: CGFloat) -> NSImage? {
    let extent = ciImage.extent
    let scale = size / max(extent.width, extent.height)

    let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let context = CIContext()
    guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else {
        return nil
    }
    return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
}
