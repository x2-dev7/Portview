import AppKit
import AVFoundation
import SwiftUI

let amber = Color(red: 1, green: 0.65, blue: 0.32)
private let paper = Color(red: 0.94, green: 0.94, blue: 0.91)
private let panel = Color(red: 0.104, green: 0.112, blue: 0.12)

struct VideoSurface: NSViewRepresentable {
    let preview: AVCaptureVideoPreviewLayer
    final class Surface: NSView {
        var preview: AVCaptureVideoPreviewLayer? {
            didSet {
                oldValue?.removeFromSuperlayer()
                if let preview { layer?.addSublayer(preview) }
                needsLayout = true
            }
        }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor
        }
        required init?(coder: NSCoder) { fatalError("Unsupported initializer") }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            preview?.frame = bounds
            CATransaction.commit()
        }
    }
    func makeNSView(context: Context) -> Surface { Surface(frame: .zero) }
    func updateNSView(_ view: Surface, context: Context) {
        if view.preview !== preview { view.preview = preview }
    }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.preview = nil }
}

// An isometric HDMI connector, drawn at any scale without a bitmap dependency.
struct ConnectorArt: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 220, y: size.height / 110)
            func face(_ points: [CGPoint], _ fill: Color, _ stroke: Color) {
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                context.fill(path, with: .color(fill))
                context.stroke(path, with: .color(stroke), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
            }
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            let edge = Color(white: 0.65)
            let dark = Color(white: 0.17)
            var cable = Path()
            cable.move(to: p(135,45))
            cable.addCurve(to: p(219,10), control1: p(178,14), control2: p(166,33))
            context.stroke(cable, with: .color(edge), style: StrokeStyle(lineWidth: 12, lineCap: .round))
            context.stroke(cable, with: .color(dark), style: StrokeStyle(lineWidth: 9, lineCap: .round))
            face([p(62,60),p(115,28),p(149,46),p(95,79)], Color(white: 0.27), edge)
            face([p(95,79),p(149,46),p(149,60),p(95,93)], Color(white: 0.145), edge)
            face([p(62,60),p(95,79),p(95,93),p(62,74)], dark, edge)
            face([p(40,76),p(63,62),p(89,77),p(66,92)], Color(red: 0.53, green: 0.33, blue: 0.21), amber)
            face([p(66,92),p(89,77),p(89,86),p(66,101)], Color(red: 0.33, green: 0.21, blue: 0.14), amber)
            face([p(40,76),p(66,92),p(66,101),p(62,102),p(41,90),p(38,85)], .black, amber)
            var contacts = Path()
            contacts.move(to: p(43,83)); contacts.addLine(to: p(61,94))
            context.stroke(contacts, with: .color(amber), lineWidth: 2)
            for x in [0, 5, 10] {
                var line = Path()
                line.move(to: p(102 + CGFloat(x), 45 - CGFloat(x) * 0.6))
                line.addLine(to: p(122 + CGFloat(x), 56 - CGFloat(x) * 0.6))
                context.stroke(line, with: .color(edge.opacity(0.65)), lineWidth: 1.2)
            }
        }
        .accessibilityHidden(true)
    }
}

struct BrandMark: View {
    var body: some View {
        Canvas { g, s in
            let k = s.width / 40
            g.scaleBy(x: k, y: k)
            var lines = Path()
            lines.move(to: CGPoint(x: 8, y: 29))
            lines.addLine(to: CGPoint(x: 8, y: 11))
            lines.addLine(to: CGPoint(x: 24, y: 11))
            lines.move(to: CGPoint(x: 32, y: 11))
            lines.addLine(to: CGPoint(x: 32, y: 29))
            lines.addLine(to: CGPoint(x: 16, y: 29))
            lines.move(to: CGPoint(x: 14, y: 23))
            lines.addLine(to: CGPoint(x: 26, y: 17))
            g.stroke(lines, with: .color(.black), style: StrokeStyle(lineWidth: 3, lineCap: .square))
        }.background(amber, in: RoundedRectangle(cornerRadius: 9))
    }
}

struct Viewer: View {
    @ObservedObject var console: Console
    @State private var showGuide = false
    @State private var showFullScreenHint = false
    private var ready: Bool { !console.videoID.isEmpty }
    var body: some View {
        VStack(spacing: 0) {
            if !console.fullScreen {
                HStack(spacing: 12) {
                    BrandMark().frame(width: 35, height: 35)
                    Text("Portview").font(.system(size: 24, weight: .semibold)).tracking(-1)
                    Spacer()
                    Circle().fill(console.playing ? Color.green : (ready ? amber : Color.gray)).frame(width: 7, height: 7)
                    Text(console.playing ? "Preview active" : (ready ? "Input available" : "Standby"))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }.padding(.horizontal, 24).frame(height: 65).background(panel)
            }
            ZStack {
                if let stream = console.stream {
                    Color.black
                    VideoSurface(preview: stream.preview)
                    if showFullScreenHint && console.fullScreen {
                        VStack {
                            Text("Press Esc to leave full screen")
                                .font(.callout).padding(.horizontal, 14).padding(.vertical, 8)
                                .background(.black.opacity(0.75), in: Capsule())
                            Spacer()
                        }.padding(.top, 25).allowsHitTesting(false)
                    }
                } else {
                    idleScreen
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { NSApp.keyWindow?.toggleFullScreen(nil) }

            if !console.fullScreen {
                controls
            }
        }
        .frame(minWidth: 700, minHeight: 450)
        .foregroundStyle(paper)
        .preferredColorScheme(.dark)
        .task(id: console.fullScreen) {
            showFullScreenHint = console.fullScreen
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled { showFullScreenHint = false }
        }
        .sheet(isPresented: $showGuide) { guide }
    }

    private var idleScreen: some View {
        ZStack {
            Color(red: 0.058, green: 0.067, blue: 0.074)
            Canvas { g, size in
                for x in stride(from: 12.0, to: size.width, by: 18) {
                    for y in stride(from: 12.0, to: size.height, by: 18) {
                        g.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.2, height: 1.2)), with: .color(.white.opacity(0.13)))
                    }
                }
            }.accessibilityHidden(true)
            VStack(spacing: 10) {
                ConnectorArt().frame(width: 177, height: 89).padding(.bottom, 6)
                Text(console.starting ? "Opening input…" : (ready ? "Ready to play" : "Connect your console"))
                    .font(.system(size: 29, weight: .semibold)).tracking(-0.9)
                Text(ready ? (console.fullScreen ? "Return to the input controls to start your preview." : "Select your inputs below, then start the preview.") : "Connect HDMI OUT to the capture card, then plug its USB into your Mac.")
                    .foregroundStyle(Color(white: 0.72)).font(.system(size: 13))
                if console.fullScreen {
                    Button("Return to inputs") { NSApp.keyWindow?.toggleFullScreen(nil) }.padding(.top, 4)
                }
            }
        }
    }

    private func picker(_ title: String, _ symbol: String, _ options: [AVCaptureDevice], _ id: String,
                        _ empty: String, _ action: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            Menu {
                if title == "Audio input" || options.isEmpty { Button(empty) { action("") } }
                ForEach(options, id: \.uniqueID) { device in
                    Button { action(device.uniqueID) } label: {
                        if device.uniqueID == id { Label(device.localizedName, systemImage: "checkmark") }
                        else { Text(device.localizedName) }
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: symbol).foregroundStyle(amber)
                    Text(options.first { $0.uniqueID == id }?.localizedName ?? empty).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }.padding(.horizontal, 10).frame(height: 33)
                    .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
            }.menuStyle(.button).buttonStyle(.plain).disabled(console.locked)
            .accessibilityLabel(title + ", " + (options.first { $0.uniqueID == id }?.localizedName ?? empty))
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 13) {
            if !console.notice.isEmpty {
                HStack {
                    Text(console.notice).font(.callout).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if let pane = console.settingsPane { Button("Open Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane) { NSWorkspace.shared.open(url) }
                    } }
                }.foregroundStyle(amber)
            }
            HStack(alignment: .bottom, spacing: 12) {
                picker("Video input", "video", console.videos, console.videoID, "No capture card", console.chooseVideo)
                picker("Audio input", "waveform", console.sounds, console.audioID, "No audio", console.selectAudio)
                Button {
                    if console.playing { console.stop() } else { Task { await console.start() } }
                } label: {
                    Label(console.playing ? "Stop preview" : "Start preview", systemImage: console.playing ? "stop.fill" : "play.fill")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 14).frame(height: 34)
                        .background(amber, in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).disabled(console.starting)
            }
            Divider()
            HStack(spacing: 12) {
                Button { console.muted.toggle() } label: {
                    Image(systemName: console.muted || console.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 19)
                }.help(console.muted ? "Unmute (M)" : "Mute (M)").accessibilityLabel(console.muted ? "Unmute" : "Mute")
                Slider(value: $console.volume, in: 0...1).frame(width: 86).controlSize(.small).tint(amber).accessibilityLabel("Preview volume")
                if console.playing {
                    Text(console.format).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { console.refresh() } label: { Image(systemName: "arrow.clockwise") }.disabled(console.locked).help("Refresh inputs").accessibilityLabel("Refresh inputs")
                Button { showGuide = true } label: { Image(systemName: "questionmark.circle") }.help("Connection guide").accessibilityLabel("Connection guide")
                Divider().frame(height: 13)
                Button { NSApp.keyWindow?.toggleFullScreen(nil) } label: { Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") }.help("Full screen (F)")
            }.buttonStyle(.plain).font(.system(size: 12))
        }.padding(.horizontal, 24).padding(.vertical, 16).background(panel)
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Connection guide").font(.title2.bold())
            Text("Connect your PlayStation’s HDMI OUT to the capture card’s HDMI IN. Connect the card to your Mac using USB-C or USB-A.")
            Text("Choose the card under Video input and its USB audio device under Audio input. Click Start preview and allow camera and microphone access when asked.")
            Text("If gameplay stays black, turn off Enable HDCP on your console. On PS5, open Settings → System → HDMI. On PS4, open Settings → System. If the card cannot display the current format, try 1080p with HDR and 120 Hz turned off.")
            Text("For sound, set the console’s output to HDMI and its audio format to Linear PCM. Portview plays through the output selected in Mac Sound settings.")
            Text("Press F or double-click the picture for full screen. Press Esc to return or M to mute.")
            HStack { Spacer(); Button("Done") { showGuide = false }.keyboardShortcut(.defaultAction) }
        }.font(.system(size: 13)).lineSpacing(3).padding(25).frame(width: 450)
    }
}
