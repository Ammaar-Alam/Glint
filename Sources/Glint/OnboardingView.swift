import AppKit
import Combine
import SwiftUI

// first run, and whenever something needs access that is missing, one step at a time
struct OnboardingView: View {
    enum Step: CaseIterable {
        case screen, accessibility, shortcuts, ready

        var isDone: Bool {
            switch self {
            case .screen: Access.screen.isGranted
            case .accessibility: Access.accessibility.isGranted
            case .shortcuts: !SystemShortcuts.screenshotsEnabled
            case .ready: false
            }
        }

        // what is still missing after a step, or from the start
        static func next(after step: Step? = nil) -> Step {
            let rest = step.flatMap { allCases.firstIndex(of: $0) }.map { allCases[($0 + 1)...] } ?? allCases[...]
            return rest.first { !$0.isDone } ?? .ready
        }
    }

    @State var step = Step.next()
    let shortcut: String?
    let allow: (Access) -> Void
    let skipKeys: () -> Void
    let relaunch: () -> Void
    let finish: () -> Void
    // survives the relaunch macOS needs before a new screen grant applies
    @AppStorage("screenAccessRequested") private var screenRequested = false
    private let poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 56, height: 56)
                // the artwork has its own margin
                .padding(.leading, -5)
                .accessibilityHidden(true)
            demo
                .frame(maxWidth: .infinity, minHeight: 104, maxHeight: 104, alignment: .leading)
                .padding(.top, 24)
                .accessibilityHidden(true)
            Spacer()
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340, alignment: .leading)
                .padding(.top, 4)
            HStack { buttons }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, 20)
        }
        .padding(.top, 16)
        .padding([.horizontal, .bottom], 28)
        // the title bar adds the rest
        .frame(width: 440, height: 368)
        .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        .animation(.easeOut(duration: 0.25), value: step)
        .onReceive(poll) { _ in if step.isDone { advance() } }
    }

    @ViewBuilder private var demo: some View {
        switch step {
        case .screen: AreaDemo()
        case .accessibility: KeysDemo(keys: ["⌘C", "⌥", "⇧⌘Z"])
        case .shortcuts: KeysDemo(keys: ["⇧⌘3", "⇧⌘4", "⇧⌘5"])
        case .ready: if let workingShortcut { KeysDemo(keys: [workingShortcut]) } else { AreaDemo() }
        }
    }

    @ViewBuilder private var buttons: some View {
        switch step {
        case .screen:
            if screenRequested { Button("Relaunch", action: relaunch).buttonStyle(SecondaryButtonStyle()) }
            primary("Allow Access") {
                screenRequested = true
                allow(.screen)
            }
        case .accessibility:
            Button("Skip") {
                skipKeys()
                advance()
            }
            .buttonStyle(SecondaryButtonStyle())
            primary("Allow Access") { allow(.accessibility) }
        case .shortcuts:
            Button("Skip", action: advance).buttonStyle(SecondaryButtonStyle())
            primary("Open Settings") { NSWorkspace.shared.open(SystemShortcuts.settingsURL) }
        case .ready:
            primary("Done", action: finish)
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
    }

    private func advance() { step = .next(after: step) }

    // nil while macOS can still answer it first
    private var workingShortcut: String? { Step.shortcuts.isDone ? shortcut : nil }

    private var title: String {
        switch step {
        case .screen: "Meet Glint"
        case .accessibility: "Show the keys you press"
        case .shortcuts: "Use the keys you know"
        case .ready: "You’re all set"
        }
    }

    private var detail: String {
        switch step {
        case .screen:
            return screenRequested ? "Once Screen & System Audio Recording is on, relaunch Glint to finish."
                : "Glint needs Screen & System Audio Recording access to capture and record your screen."
        case .accessibility:
            // System Settings renamed the list in macOS 27
            let name = if #available(macOS 27, *) { "Accessibility access (Device Control and Data Access)" } else { "Accessibility access" }
            return "Recordings can show your shortcuts as you press them. That needs \(name)."
        case .shortcuts:
            return "macOS answers these first. Turn off Screenshots in Keyboard Shortcuts, and they open Glint."
        case .ready:
            return workingShortcut.map { "Press \($0) to capture or record anything." } ?? "Glint is in your menu bar, ready to capture or record anything."
        }
    }
}

// an area being drawn over a page
private struct AreaDemo: View {
    private enum Phase: CaseIterable { case empty, drawn, faded }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach([240.0, 300, 180, 270], id: \.self) { Capsule().fill(Color.primary.opacity(0.1)).frame(width: $0, height: 10) }
            }
            .padding(.top, 14)
            if reduceMotion {
                area(1)
            } else {
                PhaseAnimator(Phase.allCases) { phase in
                    area(phase == .empty ? 0 : 1).opacity(phase == .faded ? 0 : 1)
                } animation: { phase in
                    switch phase {
                    case .empty: nil
                    case .drawn: .timingCurve(0.16, 1, 0.3, 1, duration: 1.1).delay(0.3)
                    case .faded: .easeOut(duration: 0.4).delay(1.2)
                    }
                }
            }
        }
    }

    private func area(_ drawn: CGFloat) -> some View {
        Rectangle()
            .fill(Color.glint.opacity(0.1))
            .strokeBorder(Color.glint, lineWidth: 1.5)
            .frame(width: 210 * drawn, height: 80 * drawn)
            .offset(x: 46, y: 24)
    }
}

// the key label recordings show, one shortcut after another
private struct KeysDemo: View {
    let keys: [String]
    @State private var index = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(keys[index])
            .font(.custom(KeyLabel.font, fixedSize: KeyLabel.fontSize * 1.5))
            .foregroundStyle(.white)
            .padding(.horizontal, KeyLabel.sidePadding * 1.5)
            .frame(height: KeyLabel.height * 1.5)
            .background(Color(white: 0.07, opacity: 0.9), in: RoundedRectangle(cornerRadius: KeyLabel.corner * 1.5))
            .id(index)
            .transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity), removal: .opacity))
            .task {
                guard !reduceMotion, keys.count > 1 else { return }
                while (try? await Task.sleep(for: .seconds(1.6))) != nil {
                    withAnimation(.easeOut(duration: 0.16)) { index = (index + 1) % keys.count }
                }
            }
    }
}
