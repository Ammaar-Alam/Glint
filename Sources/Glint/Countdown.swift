import AppKit
import SwiftUI

// dims the screen and counts down in the middle of what is about to be captured
@MainActor
enum Countdown {
    // false when it was canceled, area is in screen coordinates and its middle can be off every screen
    static func run(seconds: Int, over area: CGRect?) async -> Bool {
        guard seconds > 0 else { return !Task.isCancelled }
        let center = area.map { CGPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main else { return !Task.isCancelled }
        let middle = area != nil && screen.frame.contains(center) ? center : CGPoint(x: screen.frame.midX, y: screen.frame.midY)

        let model = CountdownModel(seconds: seconds)
        let ticking = Task {
            for value in stride(from: seconds, through: 1, by: -1) {
                model.remaining = value
                try await Task.sleep(for: .seconds(1))
            }
        }
        let escape = EscapeKey { ticking.cancel() }
        // clicks pass through the dim so a menu can still be opened for a timed screenshot
        let dim = panel(screen.frame, content: NSHostingView(rootView: Color.black.opacity(0.4).ignoresSafeArea()))
        dim.ignoresMouseEvents = true
        let side = CountdownDial.side
        let dial = panel(CGRect(x: (middle.x - side / 2).rounded(), y: (middle.y - side / 2).rounded(), width: side, height: side),
                         content: FirstMouseHostingView(rootView: CountdownDial(model: model) { ticking.cancel() }))
        dim.fadeIn()
        dial.fadeIn()
        let result = await withTaskCancellationHandler { await ticking.result } onCancel: { ticking.cancel() }
        escape.stop()
        // captures leave Glint's windows out, so nothing waits for these to fade
        dim.orderOut(nil)
        dial.orderOut(nil)
        if case .failure = result { return false }
        return !Task.isCancelled
    }

    private static func panel(_ frame: CGRect, content: NSView) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // over the recording controls and still under alerts
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = content
        panel.setFrame(frame, display: false)
        return panel
    }
}

@MainActor @Observable
final class CountdownModel {
    var remaining: Int

    init(seconds: Int) { remaining = seconds }
}

struct CountdownDial: View {
    static let side: CGFloat = 140
    let model: CountdownModel
    let onCancel: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: onCancel) {
            ZStack {
                Text("\(model.remaining)")
                    .font(.system(size: 60, weight: .medium, design: .rounded).monospacedDigit())
                    .id(model.remaining)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .scale(scale: 1.35).combined(with: .opacity), removal: .opacity))
                    .opacity(hovering ? 0 : 1)
                Text("Cancel")
                    .font(.system(size: 15, weight: .semibold))
                    .opacity(hovering ? 1 : 0)
            }
            .frame(width: 116, height: 116)
            .contentShape(Circle())
            .glassEffect(in: Circle())
        }
        .buttonStyle(PressButtonStyle())
        .animation(.easeOut(duration: 0.22), value: model.remaining)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .frame(width: Self.side, height: Self.side)
        .accessibilityLabel("Cancel")
        .accessibilityValue("\(model.remaining) seconds left")
    }
}
