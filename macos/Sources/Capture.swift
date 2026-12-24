import AppKit
@preconcurrency import AVFoundation
import SwiftUI

struct CaptureFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// All capture graph changes and blocking start/stop calls run on this serial queue.
final class CaptureEngine: @unchecked Sendable {
    let queue = DispatchQueue(label: "Portview.capture", qos: .userInitiated)
    private var active: AVCaptureSession?
    private var monitor: AVCaptureAudioPreviewOutput?

    func stop() {
        active?.stopRunning()
        active = nil
        monitor = nil
    }

    func volume(_ value: Float) {
        queue.async { self.monitor?.volume = value }
    }

    struct Stream {
        let session: AVCaptureSession
        let preview: AVCaptureVideoPreviewLayer
        let format: String
        let audioIssue: String?
    }

    func start(video: AVCaptureDevice, audio: AVCaptureDevice?, volume: Float) throws -> Stream {
        stop()
        let session = AVCaptureSession()
        let videoInput = try AVCaptureDeviceInput(device: video)
        session.beginConfiguration()
        guard session.canAddInput(videoInput) else {
            session.commitConfiguration()
            throw CaptureFailure("The video input is unavailable. Close other capture apps and try again.")
        }
        session.addInput(videoInput)
        var audioIssue: String?
        if let audio {
            do {
                let input = audio.uniqueID == video.uniqueID ? videoInput : try AVCaptureDeviceInput(device: audio)
                if input !== videoInput {
                    guard session.canAddInput(input) else { throw CaptureFailure("The selected audio input is busy.") }
                    session.addInputWithNoConnections(input)
                }
                let output = AVCaptureAudioPreviewOutput()
                guard session.canAddOutput(output) else { throw CaptureFailure("Audio monitoring is unavailable.") }
                session.addOutputWithNoConnections(output)
                let ports = input.ports.filter { $0.mediaType == .audio }
                guard !ports.isEmpty else { throw CaptureFailure("This input has no audio channel.") }
                let connection = AVCaptureConnection(inputPorts: ports, output: output)
                guard session.canAddConnection(connection) else { throw CaptureFailure("The selected audio format is unavailable.") }
                session.addConnection(connection)
                output.volume = volume
                monitor = output
            } catch { audioIssue = error.localizedDescription }
        }
        Self.configureFormat(video)
        session.commitConfiguration()
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspect
        guard let connection = preview.connection else {
            monitor = nil
            throw CaptureFailure("The selected device has no video preview. Try another video input.")
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        session.startRunning()
        guard session.isRunning else {
            monitor = nil
            throw CaptureFailure("The capture card could not start. Reconnect it and try again.")
        }
        active = session
        let size = CMVideoFormatDescriptionGetDimensions(video.activeFormat.formatDescription)
        let duration = CMTimeGetSeconds(video.activeVideoMinFrameDuration)
        let fps = duration > 0 && duration.isFinite ? String(format: " · %.0f fps", 1 / duration) : ""
        return Stream(session: session, preview: preview, format: "\(size.width) × \(size.height)\(fps)", audioIssue: audioIssue)
    }

    private static func configureFormat(_ device: AVCaptureDevice) {
        // Prefer smooth gameplay at up to 1080p60; leave unusual devices at their default.
        let modes = device.formats.compactMap { format -> (AVCaptureDevice.Format, Double, Int32)? in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard size.width > 0, size.height > 0, size.width <= 1920, size.height <= 1080 else { return nil }
            let rates = format.videoSupportedFrameRateRanges.filter { $0.minFrameRate <= 60.01 }
            // UVC devices can advertise nominal 60 Hz as a fixed 60.00024 Hz mode.
            guard let rate = rates.map({ $0.maxFrameRate <= 60.01 ? $0.maxFrameRate : 60 }).max(), rate >= 1 else { return nil }
            return (format, rate, size.width * size.height)
        }
        guard let best = modes.max(by: { (Int($0.1.rounded()), $0.2) < (Int($1.1.rounded()), $1.2) }),
              (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        device.activeFormat = best.0
        if let range = best.0.videoSupportedFrameRateRanges.first(where: { $0.minFrameRate <= best.1 && best.1 <= $0.maxFrameRate }) {
            let time = best.1 == range.maxFrameRate ? range.minFrameDuration : CMTime(seconds: 1 / best.1, preferredTimescale: 600_000)
            device.activeVideoMinFrameDuration = time
            device.activeVideoMaxFrameDuration = time
        }
    }
}

@MainActor
final class Console: ObservableObject {
    @Published var videos: [AVCaptureDevice] = []
    @Published var sounds: [AVCaptureDevice] = []
    @Published var videoID = ""
    @Published var audioID = ""
    @Published var stream: CaptureEngine.Stream?
    var session: AVCaptureSession? { stream?.session }
    @Published var starting = false
    @Published var format = ""
    @Published var notice = ""
    @Published var settingsPane: String?
    @Published var fullScreen = false
    @Published var muted = false { didSet { updateVolume() } }
    @Published var volume = 0.75 { didSet { updateVolume() } }
    private let engine = CaptureEngine()
    private var generation = 0
    private var observers: [NSObjectProtocol] = []
    var playing: Bool { session != nil }
    var locked: Bool { playing || starting }
    var videoName: String { videos.first { $0.uniqueID == videoID }?.localizedName ?? "Capture card" }

    init() {
        refresh()
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let current = self.session, current === note.object as? AVCaptureSession else { return }
                self.stop()
                self.notice = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription ?? "The stream was interrupted. Start it again."
            }
        })
    }

    private static func discovery(_ types: [AVCaptureDevice.DeviceType], _ media: AVMediaType?) -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: media, position: .unspecified).devices
    }

    private func captureName(_ device: AVCaptureDevice) -> Bool {
        let name = device.localizedName.lowercased()
        return ["ugreen", "hdmi", "capture", "usb video", "usb3 video"].contains(where: name.contains)
    }

    func refresh() {
        let external = Self.discovery([.external], nil)
        let video = external.filter { $0.hasMediaType(.video) || $0.hasMediaType(.muxed) }
        let audio = Self.discovery([.microphone, .external], nil).filter { $0.hasMediaType(.audio) || $0.hasMediaType(.muxed) }
        let lostVideo = !video.contains { $0.uniqueID == videoID }
        let lostAudio = !audioID.isEmpty && !audio.contains { $0.uniqueID == audioID }
        if locked && (lostVideo || lostAudio) {
            stop()
            notice = "An input was disconnected. Reconnect your capture card and start again."
        }
        videos = video
        sounds = audio
        if lostVideo {
            let saved = UserDefaults.standard.string(forKey: "video")
            videoID = (video.first { $0.uniqueID == saved } ?? video.first(where: captureName) ?? video.first)?.uniqueID ?? ""
            chooseAudio()
        } else if lostAudio || (!locked && audioID.isEmpty && UserDefaults.standard.string(forKey: "audio." + videoID) != "") {
            chooseAudio()
        }
    }

    func chooseVideo(_ id: String) {
        videoID = id
        UserDefaults.standard.set(id, forKey: "video")
        chooseAudio()
    }

    func chooseAudio() {
        guard let video = videos.first(where: { $0.uniqueID == videoID }) else { audioID = ""; return }
        if let saved = UserDefaults.standard.string(forKey: "audio." + videoID),
           saved.isEmpty || sounds.contains(where: { $0.uniqueID == saved }) { audioID = saved; return }
        let linked = Set(video.linkedDevices.map(\.uniqueID) + [videoID])
        audioID = (sounds.first { linked.contains($0.uniqueID) }
            ?? sounds.first { $0.localizedName == video.localizedName || captureName($0) })?.uniqueID ?? ""
    }

    func selectAudio(_ id: String) {
        audioID = id
        UserDefaults.standard.set(id, forKey: "audio." + videoID)
    }

    private func updateVolume() { engine.volume(muted ? 0 : Float(volume)) }

    private func permission(_ media: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: media)
        default: return false
        }
    }

    @MainActor func start() async {
        guard !locked else { return }
        generation += 1
        let token = generation
        starting = true
        notice = ""
        settingsPane = nil
        let cameraAllowed = await permission(.video)
        guard generation == token else { return }
        guard cameraAllowed else {
            starting = false
            notice = "Allow Camera access for Portview in Privacy & Security, then try again."
            settingsPane = "Camera"
            return
        }
        // Device names can become available only after camera authorization.
        starting = false
        refresh()
        guard let video = videos.first(where: { $0.uniqueID == videoID }) else {
            notice = "No external video input was found. Check the USB connection and refresh the inputs."
            return
        }
        starting = true
        var sound = sounds.first { $0.uniqueID == audioID }
        if sound != nil, !(await permission(.audio)) {
            guard generation == token else { return }
            sound = nil
            notice = "Video only. Allow Microphone access in Privacy & Security, then restart the preview for sound."
            settingsPane = "Microphone"
        }
        guard generation == token else { return }
        let selectedSound = sound
        let level = muted ? 0 : Float(volume)
        let engine = self.engine
        engine.queue.async {
            let result = Result { try engine.start(video: video, audio: selectedSound, volume: level) }
            DispatchQueue.main.async {
                guard self.generation == token else { return }
                self.starting = false
                switch result {
                case .success(let stream):
                    self.format = stream.format
                    self.stream = stream
                    if let issue = stream.audioIssue { self.notice = "Video only. " + issue }
                    self.updateVolume()
                case .failure(let error): self.notice = error.localizedDescription
                }
            }
        }
    }

    func stop() {
        generation += 1
        stream = nil
        starting = false
        format = ""
        notice = ""
        settingsPane = nil
        let engine = self.engine
        engine.queue.async { engine.stop() }
    }
}
