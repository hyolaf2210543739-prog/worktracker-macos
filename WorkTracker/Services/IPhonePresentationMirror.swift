import AVFoundation
import Combine
import CoreMediaIO
import Foundation

struct PresentationPhoneDevice: Identifiable, Equatable {
    let id: String
    let name: String
}

/// 只读取系统提供的 iOS 屏幕源，不调用 Continuity Camera，不录音或录制文件。
@MainActor
final class IPhonePresentationMirror: ObservableObject {
    enum State { case idle, preparing, live, failed }
    @Published private(set) var devices: [PresentationPhoneDevice] = []
    @Published var selectedDeviceID: String?
    @Published private(set) var state: State = .idle
    @Published private(set) var message = "用数据线连接 iPhone，解锁并信任这台 Mac。"
    @Published private(set) var needsCameraPermission = false
    @Published private(set) var isRefreshing = false
    private var observers: [NSObjectProtocol] = []
    private var generation = UUID()
    private var connectionTask: Task<Void, Never>?
    private var activeDeviceID: String?
    private lazy var engine = PresentationPhoneCapture { [weak self] event in
        Task { @MainActor in self?.receive(event) }
    }

    var session: AVCaptureSession { engine.session }
    var isConnected: Bool { state == .live || state == .preparing }

    func startDiscovery() {
        guard observers.isEmpty else { refresh(); return }
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in Task { @MainActor in self?.refresh() }
            })
        }
        refresh()
    }

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        engine.discover { [weak self] items in
            Task { @MainActor in
                guard let self else { return }
                self.isRefreshing = false
                self.devices = items
                if let active = self.activeDeviceID, !items.contains(where: { $0.id == active }) {
                    self.disconnect()
                    self.state = .failed
                    self.message = "iPhone 已断开，请重新连接并解锁后再试。"
                }
                if !items.contains(where: { $0.id == self.selectedDeviceID }) {
                    self.selectedDeviceID = items.first?.id
                }
            }
        }
    }

    func connect() {
        guard let id = selectedDeviceID else { refresh(); return }
        connectionTask?.cancel()
        let token = UUID()
        generation = token
        state = .preparing
        needsCameraPermission = false
        message = "正在连接 iPhone 画面…"
        connectionTask = Task { [weak self] in
            let allowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: allowed = true
            case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
            default: allowed = false
            }
            guard let self, !Task.isCancelled, self.generation == token else { return }
            guard allowed else {
                self.state = .failed
                self.needsCameraPermission = true
                self.message = "请在系统设置中允许本软件访问摄像头，系统通过该权限提供 iPhone 屏幕源。"
                return
            }
            self.activeDeviceID = id
            self.engine.start(deviceID: id, token: token)
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            guard !Task.isCancelled, self.generation == token, self.state == .preparing else { return }
            self.message = "仍在等待手机画面，请确认 iPhone 已解锁、已信任 Mac，且没有其他软件占用它。"
        }
    }

    func disconnect() {
        generation = UUID()
        connectionTask?.cancel()
        connectionTask = nil
        activeDeviceID = nil
        engine.stop()
        state = .idle
        message = "投屏已停止。需要时可以重新连接。"
    }

    func stop() {
        disconnect()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    private func receive(_ event: PresentationPhoneCapture.Event) {
        switch event {
        case let .live(token):
            guard token == generation else { return }
            connectionTask?.cancel()
            state = .live
            message = "实时画面 · 在 iPhone 上操作"
        case let .failed(token, reason):
            guard token == generation else { return }
            connectionTask?.cancel()
            state = .failed
            activeDeviceID = nil
            message = reason
            engine.stop()
        }
    }
}

/// startRunning / stopRunning 以及配置全部在同一串行队列，避免阻塞 SwiftUI。
private final class PresentationPhoneCapture: @unchecked Sendable {
    enum Event { case live(UUID), failed(UUID, String) }
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.worktracker.presentation.phone-session")
    private let frames = DispatchQueue(label: "com.worktracker.presentation.phone-frames")
    private let onEvent: (Event) -> Void
    private var frameObserver: PresentationPhoneFrames?
    private var errorObserver: NSObjectProtocol?

    init(onEvent: @escaping (Event) -> Void) { self.onEvent = onEvent }

    func discover(completion: @escaping ([PresentationPhoneDevice]) -> Void) {
        queue.async {
            Self.enableScreenSources()
            let items = Self.screenDevices().map { PresentationPhoneDevice(id: $0.uniqueID, name: $0.localizedName) }
            completion(items)
        }
    }

    private static func enableScreenSources() {
        var property = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyAllowScreenCaptureDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var enabled: UInt32 = 1
        CMIOObjectSetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &property,
                                 0, nil, UInt32(MemoryLayout<UInt32>.size), &enabled)
    }

    private static func screenDevices() -> [AVCaptureDevice] {
        // 按媒体类型发现。屏幕源在不同系统可能报告为 muxed 或 video。
        let video = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video,
                                                     position: .unspecified).devices
        let muxed = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .muxed,
                                                     position: .unspecified).devices
        var seen: Set<String> = []
        return (muxed + video).filter { device in
            let model = device.modelID.lowercased()
            let isScreen = device.hasMediaType(.muxed) || model.contains("ios") || model.contains("iphone")
                || model.contains("ipad") || model.contains("screen")
            return device.isConnected && device.deviceType != .continuityCamera && isScreen
                && seen.insert(device.uniqueID).inserted
        }.sorted { $0.localizedName.localizedStandardCompare($1.localizedName) == .orderedAscending }
    }

    func start(deviceID: String, token: UUID) {
        queue.async { [self] in
            clearSession()
            Self.enableScreenSources()
            guard let device = Self.screenDevices().first(where: { $0.uniqueID == deviceID }) else {
                onEvent(.failed(token, "没有找到这台 iPhone，请重新连接、解锁并点击“刷新设备”。"))
                return
            }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                let observer = PresentationPhoneFrames { [onEvent] in onEvent(.live(token)) }
                output.setSampleBufferDelegate(observer, queue: frames)
                session.beginConfiguration()
                if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
                guard session.canAddInput(input) else {
                    session.commitConfiguration()
                    onEvent(.failed(token, "系统暂时无法读取这个屏幕源，请关闭其他投屏软件后重试。"))
                    return
                }
                session.addInput(input)
                guard session.canAddOutput(output) else {
                    session.removeInput(input)
                    session.commitConfiguration()
                    onEvent(.failed(token, "系统无法输出 iPhone 画面，请重新连接设备后重试。"))
                    return
                }
                session.addOutput(output)
                session.commitConfiguration()
                frameObserver = observer
                errorObserver = NotificationCenter.default.addObserver(
                    forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
                ) { [onEvent] notification in
                    let error = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
                    onEvent(.failed(token, error?.localizedDescription ?? "iPhone 画面读取中断，请重新连接。"))
                }
                session.startRunning()
                if !session.isRunning {
                    onEvent(.failed(token, "iPhone 屏幕源未能启动，请确认手机已解锁并信任 Mac。"))
                }
            } catch {
                onEvent(.failed(token, "连接失败：\(error.localizedDescription)"))
            }
        }
    }

    func stop() { queue.async { [self] in clearSession() } }

    private func clearSession() {
        if let errorObserver { NotificationCenter.default.removeObserver(errorObserver) }
        errorObserver = nil
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        session.commitConfiguration()
        frameObserver = nil
    }
}

private final class PresentationPhoneFrames: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let onFirstFrame: () -> Void
    private var receivedFrame = false
    init(onFirstFrame: @escaping () -> Void) { self.onFirstFrame = onFirstFrame }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard !receivedFrame, CMSampleBufferIsValid(sampleBuffer),
              CMSampleBufferGetImageBuffer(sampleBuffer) != nil else { return }
        receivedFrame = true
        onFirstFrame()
    }
}
