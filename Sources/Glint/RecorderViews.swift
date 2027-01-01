import AppKit
import AVFoundation
import SwiftUI

// what goes into a recording as one row of small named switches
struct RecordingBarControls: View {
    @Binding var options: RecordingOptions
    @State private var microphones: [Device] = []
    @State private var cameras: [Device] = []

    var body: some View {
        HStack(spacing: 2) {
            toggle("Audio", help: "Record system audio", on: "speaker.wave.2.fill", off: "speaker.slash", isOn: $options.capturesSystemAudio)
            toggle("Mic", help: "Record the microphone, right-click to choose one", on: "mic.fill", off: "mic.slash", isOn: $options.capturesMicrophone)
                .contextMenu { devices(microphones, selection: \.microphoneDeviceID, enabled: \.capturesMicrophone) }
            toggle("Camera", help: "Show your camera, right-click to choose one", on: "video.fill", off: "video.slash", isOn: $options.capturesCamera)
                .contextMenu { devices(cameras, selection: \.cameraDeviceID, enabled: \.capturesCamera) }
            BarDivider()
            toggle("Cursor", help: "Show the pointer", on: "cursorarrow", off: "cursorarrow.slash", isOn: $options.showsCursor)
            toggle("Clicks", help: "Highlight clicks", on: "cursorarrow.click.2", off: "cursorarrow.click", isOn: $options.showsClicks)
            toggle("Keys", help: "Show keys you press, right-click for shortcuts only", on: "keyboard.fill", off: "keyboard", isOn: $options.showsKeystrokes)
                .contextMenu { Toggle("Only Shortcuts", isOn: $options.keystrokesOnlyShortcuts) }
            toggle("Hide Icons", help: "Hide desktop icons while recording", on: "eye.slash", off: "eye", isOn: $options.hideDesktop)
        }
        // the first lookup wakes the whole audio system, far too slow to do while drawing
        .task {
            (microphones, cameras) = await Task.detached(priority: .userInitiated) {
                (Device.connected([.microphone, .external], media: .audio), Device.connected([.builtInWideAngleCamera, .external, .continuityCamera], media: .video))
            }.value
        }
    }

    private func toggle(_ title: String, help: String, on: String, off: String, isOn: Binding<Bool>) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            VStack(spacing: 3) {
                Image(systemName: isOn.wrappedValue ? on : off)
                    .font(.system(size: 13, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(height: 16)
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .foregroundStyle(Color.primary.opacity(isOn.wrappedValue ? 1 : 0.4))
            .frame(maxWidth: .infinity)
            .animation(.easeOut(duration: 0.15), value: isOn.wrappedValue)
        }
        .buttonStyle(ToolButtonStyle(size: CGSize(width: 0, height: 40)))
        .help(help)
        .accessibilityLabel(help)
        .accessibilityValue(isOn.wrappedValue ? "On" : "Off")
    }

    // right click picks the device, choosing one also turns the input on
    @ViewBuilder
    private func devices(_ list: [Device], selection: WritableKeyPath<RecordingOptions, String?>, enabled: WritableKeyPath<RecordingOptions, Bool>) -> some View {
        ForEach([nil] + list.map(Optional.some), id: \.?.id) { device in
            Button {
                options[keyPath: selection] = device?.id
                options[keyPath: enabled] = true
            } label: {
                if options[keyPath: selection] == device?.id { Label(device?.name ?? "System Default", systemImage: "checkmark") }
                else { Text(device?.name ?? "System Default") }
            }
        }
    }

    private struct Device: Sendable {
        let id: String
        let name: String

        nonisolated static func connected(_ types: [AVCaptureDevice.DeviceType], media: AVMediaType) -> [Device] {
            AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: media, position: .unspecified).devices.map { Device(id: $0.uniqueID, name: $0.localizedName) }
        }
    }
}

@MainActor
protocol RecordingStatus: AnyObject {
    var state: RecordingState { get }
    var elapsed: TimeInterval { get }
    var counting: Bool { get }
    var microphoneLevel: Double { get }
    var captureRect: CGRect { get }
    var clicks: [VideoClick] { get }
    var keys: KeystrokeLog { get }
}

extension RecordingController: RecordingStatus {}

// floating capsule shown while a recording runs
struct RecordingControls: View {
    let recorder: any RecordingStatus
    var showsMicrophone = false
    var saving = false
    let onPause: () -> Void
    let onStop: () -> Void
    let onCancel: () -> Void
    let onRestart: () -> Void
    let onDelete: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            if saving || recorder.state == .stopping {
                ProgressView().controlSize(.small).padding(.leading, 8)
                Text("Saving").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 8)
            } else if recorder.state == .preparing || recorder.state == .idle {
                status(nil)
                tool("xmark", help: "Cancel", action: onCancel)
            } else {
                status(AppDelegate.duration(recorder.elapsed))
                if showsMicrophone { microphone }
                BarDivider()
                tool(recorder.state == .paused ? "play.fill" : "pause.fill", help: recorder.state == .paused ? "Resume" : "Pause", action: onPause)
                tool("arrow.counterclockwise", help: "Restart", action: onRestart)
                tool("trash", help: "Delete", action: onDelete)
                Button(action: onStop) {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(.white).frame(width: 10, height: 10)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.red))
                }
                .buttonStyle(PressButtonStyle())
                .help("Stop")
                .accessibilityLabel("Stop")
                .padding(.leading, 4)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 40)
        .clipShape(Capsule())
        .glassEffect(in: Capsule())
        // the countdown has its own cancel
        .opacity(recorder.counting ? 0 : 1)
        .animation(recorder.counting ? nil : .easeOut(duration: 0.2), value: recorder.counting)
        .animation(.snappy(duration: 0.22), value: recorder.state)
        .animation(.snappy(duration: 0.22), value: saving)
        .fixedSize()
        .padding(16)
    }

    private func status(_ text: String?) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(recorder.state == .paused ? Color.secondary : Color.red)
                .frame(width: 8, height: 8)
                // breathes with the recorder's clock, a repeating animation here keeps a whole core busy
                .opacity(recorder.state == .recording && !reduceMotion ? 0.7 + 0.3 * cos(recorder.elapsed * 3.5) : 1)
            if let text {
                Text(text)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(recorder.state == .paused ? Color.secondary : Color.primary)
                    .contentTransition(.numericText())
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(recorder.state == .paused ? "Paused" : "Recording")
        .accessibilityValue(text ?? "")
    }

    private var microphone: some View {
        HStack(spacing: 3) {
            Image(systemName: "mic.fill").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.primary.opacity(0.14))
                Capsule().fill(Color.primary).frame(height: max(2, 14 * min(1, recorder.microphoneLevel)))
            }
            .frame(width: 3, height: 14)
        }
        .padding(.trailing, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone level")
        .accessibilityValue("\(Int(recorder.microphoneLevel * 100)) percent")
    }

    private func tool(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).contentTransition(.symbolEffect(.replace)) }
            .buttonStyle(ToolButtonStyle())
            .help(help)
            .accessibilityLabel(help)
    }
}

// the recorded area stays lit with an outline while the rest dims
// everything here is in global top-left coordinates, moved to the panel's screen
struct RecordingFrame: View {
    let recorder: any RecordingStatus
    let options: RecordingOptions
    let screen: CGRect
    // nil for screens and windows, which get no outline
    let area: CGRect?
    let controls: CGRect

    var body: some View {
        ZStack {
            if let area {
                let hole = area.offsetBy(dx: -screen.minX, dy: -screen.minY)
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: screen.size))
                    path.addRect(hole)
                }
                .fill(Color.black.opacity(0.25), style: FillStyle(eoFill: true))
                Rectangle()
                    .strokeBorder(Color.white, lineWidth: 1.5)
                    .shadow(color: .black.opacity(0.35), radius: 2)
                    .frame(width: hole.width + 3, height: hole.height + 3)
                    .position(x: hole.midX, y: hole.midY)
            }
            RecordingInput(recorder: recorder, options: options, screen: screen, controls: controls)
        }
        .frame(width: screen.width, height: screen.height)
        .ignoresSafeArea()
    }
}

// clicks and keys as they happen, where and when the finished video shows them
private struct RecordingInput: View {
    let recorder: any RecordingStatus
    let options: RecordingOptions
    let screen: CGRect
    let controls: CGRect
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let area = recorder.captureRect.offsetBy(dx: -screen.minX, dy: -screen.minY)
        let unit = max(area.width, area.height) / 1920
        ZStack {
            if recorder.state == .recording {
                if options.showsClicks {
                    // a click lasts half a second, so only the latest few can still be showing
                    ForEach(Array(recorder.clicks.suffix(8).enumerated()), id: \.offset) { _, click in
                        if let progress = click.ringProgress(at: recorder.elapsed) { ring(click, progress: progress, area: area, unit: unit) }
                    }
                }
                if let key = recorder.keys.shown(at: recorder.elapsed, onlyShortcuts: options.keystrokesOnlyShortcuts) {
                    label(key, area: area, scale: KeyLabel.scale(for: area.size) * unit)
                }
            }
        }
        .frame(width: screen.width, height: screen.height)
        .animation(.easeOut(duration: 0.15), value: recorder.state)
    }

    private func ring(_ click: VideoClick, progress: Double, area: CGRect, unit: Double) -> some View {
        let radius = VideoClick.ringRadius(progress) * VideoClick.size(for: area.size) * unit
        return Circle()
            .stroke(Color(nsColor: VideoEdits().clickColor.nsColor), lineWidth: max(4, 3 * unit))
            .frame(width: radius * 2, height: radius * 2)
            .opacity(1 - progress)
            .position(x: area.minX + click.position.x * area.width, y: area.minY + click.position.y * area.height)
    }

    private func label(_ key: VideoKeystroke.Look, area: CGRect, scale: Double) -> some View {
        let height = KeyLabel.height * scale
        var bottom = area.maxY - area.height * KeyLabel.inset
        // steps above the recording controls when they sit inside the recorded area
        let bar = controls.offsetBy(dx: -screen.minX, dy: -screen.minY)
        if bar.intersects(CGRect(x: area.minX, y: bottom - height, width: area.width, height: height)) { bottom = bar.minY }
        return Text(key.text)
            .font(.custom(KeyLabel.font, fixedSize: KeyLabel.fontSize * scale))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .padding(.horizontal, KeyLabel.sidePadding * scale)
            .frame(height: height)
            .background(Color(white: 0.07, opacity: 0.9), in: RoundedRectangle(cornerRadius: KeyLabel.corner * scale))
            .frame(maxWidth: area.width * 0.9)
            .scaleEffect(reduceMotion ? 1 : key.scale)
            .opacity(key.opacity)
            .position(x: area.midX, y: bottom - height / 2)
    }
}
