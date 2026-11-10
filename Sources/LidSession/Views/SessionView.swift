import AppKit
import SessionCore
import SwiftUI

struct SessionView: View {
    @ObservedObject var session: SessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center) {
                Image(systemName: "laptopcomputer")
                    .font(.title2).foregroundStyle(session.isActive ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Liddle").font(.headline)
                    Text("A little more time, lid closed.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(session.phase.title).font(.caption.weight(.medium))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.quaternary, in: Capsule())
            }

            if session.isActive {
                Text(session.countdown).font(.system(size: 40, weight: .medium, design: .rounded))
                    .monospacedDigit().contentTransition(.numericText())
                    .accessibilityLabel("Time remaining: \(session.countdown)")
            } else {
                Picker("End after", selection: $session.minutes) {
                    ForEach(SessionPolicy.durations, id: \.self) { Text("\($0) min").tag($0) }
                }
                .pickerStyle(.segmented).disabled(session.isBusy)
            }

            VStack(spacing: 10) {
                statusRow("thermometer.medium", "Thermal state", session.thermal)
                statusRow("leaf", "Low Power Mode", session.powerMode)
                statusRow("sun.min", "Built-in display", session.isActive ? "12%" : "Restores after session")
                statusRow("battery.25percent", "Battery reserve", "Stops at 10%")
            }.font(.caption)

            Text(session.detail).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                session.isActive ? session.end() : session.start()
            } label: {
                HStack {
                    Spacer()
                    if session.isBusy { ProgressView().controlSize(.small) }
                    Text(session.isActive ? "End session" : session.isBusy ? "Please wait…" : "Start session")
                    Spacer()
                }.padding(.vertical, 5)
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.isBusy || session.needsRecovery || !session.canControl)

            if session.needsRecovery {
                Button("Restore sleep, brightness & power mode") { session.recover() }
                    .disabled(session.isBusy || !session.canControl)
                Text("Restores settings saved at session start. Stop other keep-awake tools first.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Text(
                "Stops for serious heat, timeout, or an unresponsive app. Thermal state is not a temperature reading. Avoid enclosed bags while running."
            )
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Divider()
            HStack {
                Text("Manual restart after every cutoff").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).font(.caption)
            }
        }
        .padding(20)
        .frame(width: 350)
    }

    private func statusRow(_ icon: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).frame(width: 16).foregroundStyle(.secondary)
            Text(label)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }
}
