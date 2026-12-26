import AppKit
import SessionCore
import SwiftUI

struct SessionView: View {
    @ObservedObject var session: SessionController
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var secondary: Color { .white.opacity(contrast == .increased ? 1 : 0.86) }
    private var idle: Bool { session.phase == .idle }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "laptopcomputer").font(.system(size: 16, weight: .medium))
                Text("Liddle").font(.system(size: 16, weight: .semibold))
                    .help(
                        "Liddle "
                            + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
                                as? String ?? ""))
                Spacer()
                Circle().fill(session.needsRecovery ? .orange : session.isActive ? .mint : secondary)
                    .frame(width: 6, height: 6)
                Text(session.canControl ? session.phase.title : "Read only")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(secondary)
            }
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)

            SessionDial(
                seconds: session.isActive ? session.remaining : session.minutes * 60,
                running: session.isActive, recovery: session.needsRecovery
            ).padding(.vertical, 20)

            if idle {
                durationPicker
            }
            Text(session.detail)
                .font(.system(size: 12)).foregroundStyle(secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .shadow(color: .black.opacity(0.48), radius: 2, y: 1)
                .padding(.vertical, 13)

            mainAction
            if session.canKeepBrightness && session.needsRecovery && !session.isBusy {
                Button("Restore saved settings instead") { session.recover() }
                    .buttonStyle(.plain).foregroundStyle(.white).padding(.top, 12)
            }

            VStack(spacing: 10) {
                row("thermometer.medium", "Thermal pressure", session.thermal)
                row("leaf", "Low Power Mode", session.powerMode)
                row("sun.min", "Built-in display", session.isActive ? "12%" : "12% in session")
                row("battery.25percent", "Battery cutoff", "10%")
            }
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
            .padding(.vertical, 19)

            HStack {
                Text("Keep vents clear. Never run in a bag.")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.plain).keyboardShortcut("q")
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(secondary)
            .shadow(color: .black.opacity(0.48), radius: 2, y: 1)
            .padding(.top, 9)
        }
        .padding(.horizontal, 24).padding(.top, 17).padding(.bottom, 18)
        .frame(width: 368)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.white)
        .background {
            ZStack {
                if !opaque { WindowGlass() }
                LinearGradient(
                    colors: [.black.opacity(0.15), .black.opacity(0.33)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                .background(opaque ? Color(white: 0.12) : Color.clear)
                RadialGradient(
                    colors: [.white.opacity(0.075), .clear],
                    center: UnitPoint(x: 0.10, y: 0), startRadius: 0, endRadius: 310)
            }.ignoresSafeArea()
        }
        .preferredColorScheme(.dark)
    }

    private var durationPicker: some View {
        HStack(spacing: 2) {
            ForEach(SessionPolicy.durations, id: \.self) { minutes in
                let selected = session.minutes == minutes
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { session.minutes = minutes }
                } label: {
                    Text("\(minutes) min")
                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .monospacedDigit()
                        .foregroundStyle(selected ? .white : secondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .overlay(alignment: .bottom) {
                            if selected {
                                Circle().fill(.white).frame(width: 4, height: 4)
                                    .shadow(color: .white.opacity(0.9), radius: 4)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(FloatingControl())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Session duration")
        .disabled(!session.canControl)
    }

    private var actionTitle: String {
        if session.isBusy { return session.phase.title + "…" }
        if session.needsRecovery {
            return session.canKeepBrightness ? "Keep current brightness" : "Restore saved settings"
        }
        return session.isActive ? "End session" : "Start session"
    }

    private var mainAction: some View {
        Button {
            if session.needsRecovery {
                session.canKeepBrightness ? session.keepBrightness() : session.recover()
            } else {
                session.isActive ? session.end() : session.start()
            }
        } label: {
            HStack(spacing: 8) {
                if session.isBusy {
                    ProgressView().controlSize(.small)
                } else if !session.needsRecovery {
                    Image(systemName: session.isActive ? "stop.fill" : "play.fill")
                        .font(.system(size: 13)).accessibilityHidden(true)
                }
                Text(actionTitle).font(.system(size: 18, weight: .semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
            .background {
                EllipticalGradient(
                    colors: [.white.opacity(0.11), .clear],
                    center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            }
        }
        .buttonStyle(FloatingControl())
        .disabled(session.isBusy || !session.canControl)
    }

    private func row(_ symbol: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).frame(width: 17).foregroundStyle(.white).accessibilityHidden(true)
            Text(label).foregroundStyle(secondary)
            Spacer()
            Text(value).fontWeight(.medium)
        }.font(.system(size: 12)).accessibilityElement(children: .combine)
    }
}

private struct FloatingControl: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .shadow(
                color: .black.opacity(0.55), radius: configuration.isPressed ? 1 : 4,
                y: configuration.isPressed ? 0 : 2
            )
            .opacity(!enabled ? 0.62 : configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private struct WindowGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
