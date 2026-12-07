import AppKit
import SwiftUI

final class SlimClipAppDelegate: NSObject, NSApplicationDelegate {
    var onOpenURLs: (([URL]) -> Void)?
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if !pendingURLs.isEmpty, let handler = onOpenURLs {
            let urls = pendingURLs
            pendingURLs.removeAll()
            handler(urls)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let handler = onOpenURLs {
            handler(urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct SlimClipApp: App {
    @NSApplicationDelegateAdaptor(SlimClipAppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("SlimClip · 视频轻压") {
            ContentView(state: state)
                .onAppear {
                    appDelegate.onOpenURLs = { urls in
                        Task { @MainActor in
                            state.addURLs(urls)
                        }
                    }
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 960, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("添加视频或文件夹…") {
                    state.pickFiles()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandMenu("压缩") {
                Button("开始压缩") {
                    state.startCompression()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(state.isRunning || state.items.isEmpty)

                Button("停止压缩") {
                    state.stopCompression()
                }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!state.isRunning)

                Divider()

                Button("清空队列") {
                    state.clearQueue()
                }
                .disabled(state.isRunning || state.items.isEmpty)
            }
        }
    }
}
