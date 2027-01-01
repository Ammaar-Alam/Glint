import AppKit
import SwiftUI

// the permissions whose lists in System Settings take a dragged app
enum Access {
    case screen, accessibility

    var isGranted: Bool {
        switch self {
        case .screen: CGPreflightScreenCaptureAccess()
        case .accessibility: AXIsProcessTrusted()
        }
    }

    var settings: URL {
        switch self {
        case .screen: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        case .accessibility: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        }
    }

    var reason: String {
        switch self {
        case .screen: "This lets Glint capture and record your screen."
        case .accessibility: "This lets recordings show the keys you press."
        }
    }
}

// opens a permission in System Settings and floats Glint's icon next to it, ready to drag into the list
@MainActor
final class AccessGuide {
    private var panel: NSPanel?
    private var timer: Timer?
    private var hasAppeared = false

    private static let settings = "com.apple.systempreferences"

    func show(_ access: Access, onGranted: @escaping () -> Void) {
        close()
        NSWorkspace.shared.open(access.settings)
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSHostingView(rootView: AccessGuideView(reason: access.reason))
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        self.panel = panel
        // follows the settings window while it is open, and stops once access is on
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.follow(access, onGranted: onGranted) }
        }
    }

    func close() {
        timer?.invalidate()
        timer = nil
        panel?.close()
        panel = nil
        hasAppeared = false
    }

    private func follow(_ access: Access, onGranted: () -> Void) {
        if access.isGranted { close(); onGranted(); return }
        guard let panel else { return }
        guard let window = Self.settingsFrame(), let screen = NSScreen.screens.first(where: { $0.frame.intersects(window) }) else {
            panel.orderOut(nil)
            // closing its window quits System Settings
            if hasAppeared, NSRunningApplication.runningApplications(withBundleIdentifier: Self.settings).isEmpty { close() }
            return
        }
        panel.setFrameOrigin(Self.origin(for: panel.frame.size, below: window, in: screen.visibleFrame))
        if !panel.isVisible { panel.fadeIn() }
        hasAppeared = true
    }

    // under the list on the right side of the window, or over its bottom edge when there is no room below
    nonisolated static func origin(for size: CGSize, below window: CGRect, in screen: CGRect) -> CGPoint {
        let sidebar: CGFloat = 215
        let x = window.minX + sidebar + (window.width - sidebar - size.width) / 2
        return CGPoint(x: min(max(x, screen.minX), screen.maxX - size.width),
                       y: max(window.minY - size.height - 10, screen.minY + 10))
    }

    // nil while another app is in front, window positions are readable without any permission
    private static func settingsFrame() -> CGRect? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: settings).first, app.isActive,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let window = windows.first(where: { $0[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0 }),
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
        return CaptureGeometry.cocoaRect(fromQuartz: frame, primaryHeight: CGDisplayBounds(CGMainDisplayID()).height)
    }
}

struct AccessGuideView: View {
    let reason: String

    var body: some View {
        HStack(spacing: 16) {
            AppIconDragSource().frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text("Drag Glint into the list above").font(.system(size: 13, weight: .semibold))
                Text(reason)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 264, alignment: .leading)
            RisingArrow().frame(width: 12, height: 34).accessibilityHidden(true)
        }
        .padding(.leading, 14)
        .padding(.trailing, 20)
        .padding(.vertical, 14)
        .glassEffect(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(12)
    }
}

// a hairline arrow that draws itself upward, then fades
private struct RisingArrow: View {
    private enum Phase: CaseIterable { case empty, drawn, faded }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            arrow(drawn: 1)
        } else {
            PhaseAnimator(Phase.allCases) { phase in
                arrow(drawn: phase == .empty ? 0 : 1).opacity(phase == .faded ? 0 : 1)
            } animation: { phase in
                switch phase {
                case .empty: nil
                case .drawn: .timingCurve(0.16, 1, 0.3, 1, duration: 1.1)
                case .faded: .easeOut(duration: 0.5).delay(0.7)
                }
            }
        }
    }

    private func arrow(drawn: CGFloat) -> some View {
        // two mirrored halves, so both sides of the tip appear together
        let line = Half().trim(to: drawn).stroke(Color.glint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        return ZStack { line; line.scaleEffect(x: -1) }
    }

    private struct Half: Shape {
        func path(in rect: CGRect) -> Path {
            Path {
                $0.move(to: CGPoint(x: rect.midX, y: rect.maxY))
                $0.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
                $0.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.width / 2))
            }
        }
    }
}

// Glint's icon as a file that System Settings accepts, which SwiftUI's own dragging does not provide
private struct AppIconDragSource: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSImageView, NSDraggingSource {
        init() {
            super.init(frame: .zero)
            image = NSApp.applicationIconImage
            imageScaling = .scaleProportionallyUpOrDown
            setAccessibilityLabel("Glint")
            setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        }

        required init?(coder: NSCoder) { nil }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDragged(with event: NSEvent) {
            guard alphaValue == 1 else { return }
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(bounds, contents: image)
            beginDraggingSession(with: [item], event: event, source: self)
            alphaValue = 0.25
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
        func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { alphaValue = 1 }
    }
}
