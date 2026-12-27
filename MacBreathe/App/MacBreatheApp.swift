import AppKit
import SwiftUI

@main
struct MacBreatheApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(controller: appDelegate.controller)
        } label: {
            Image(systemName: appDelegate.controller.menuBarSymbolName)
                .symbolRenderingMode(.monochrome)
                .accessibilityLabel("MacBreathe — \(appDelegate.controller.runState.label)")
        }
        .menuBarExtraStyle(.window)
    }
}

/// Bridges AppKit lifecycle and termination signals so original keyboard brightness
/// is restored whenever macOS terminates the app or the user quits from anywhere.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let controller = AppController()

    private var sigtermSource: DispatchSourceSignal?
    private var sigintSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Reinforce menu-bar-only accessory behavior alongside LSUIElement = true.
        NSApp.setActivationPolicy(.accessory)
        installSignalHandlers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.prepareForTermination()
    }

    private func installSignalHandlers() {
        // Ignore default termination handlers so DispatchSourceSignal receives them cleanly.
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)

        sigtermSource = makeSignalSource(SIGTERM)
        sigintSource = makeSignalSource(SIGINT)
    }

    private func makeSignalSource(_ sig: Int32) -> DispatchSourceSignal {
        let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.controller.prepareForTermination()
                exit(0)
            }
        }
        source.resume()
        return source
    }
}
