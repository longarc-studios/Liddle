import AppKit
import Foundation
import SessionCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }
    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        SessionController.shared.shouldTerminate()
    }
}

@main
struct LidSessionApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var session = SessionController.shared

    init() {
        let args = CommandLine.arguments
        if args.dropFirst().first == "--brightness-guard" {
            guard args.count == 5, let seconds = Int(args[3]), let pid = Int32(args[4]) else {
                exit(2)
            }
            exit(BrightnessGuard.run(lease: URL(fileURLWithPath: args[2]), seconds: seconds, appPID: pid))
        }
        if args.contains("--diagnose") {
            do {
                let brightness = try DisplayBrightness().read()
                print(
                    "SleepDisabled=\(String(describing: PowerStatus.sleepDisabled())) brightness=\(brightness) thermal=\(SessionPolicy.thermalLabel(ProcessInfo.processInfo.thermalState))"
                )
                if let failure = UserDefaults.standard.string(forKey: "lastPowerGuardFailure") {
                    print("Power guard diagnostic: \(failure)")
                }
                exit(0)
            } catch {
                fputs("\(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
    }

    var body: some Scene {
        Window("Liddle", id: "session") {
            SessionView(session: session)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        MenuBarExtra {
            SessionView(session: session)
        } label: {
            HStack {
                Image(
                    systemName: session.needsRecovery
                        ? "exclamationmark.triangle"
                        : session.isActive ? "laptopcomputer.and.arrow.down" : "laptopcomputer")
                if session.isActive { Text(session.menuTitle).monospacedDigit() }
            }
            .accessibilityLabel("Liddle: \(session.phase.title)")
        }
        .menuBarExtraStyle(.window)
    }
}
