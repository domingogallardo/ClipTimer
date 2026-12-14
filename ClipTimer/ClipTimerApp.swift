//
//  ClipTimerApp.swift
//  ClipTimer
//
//  Created by Domingo Gallardo
//

import SwiftUI

// MARK: - AppDelegate for handling app lifecycle
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    let taskStore = TaskStore()
    lazy var automation = AutomationServer(store: taskStore)
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Disable automatic window tabbing for single-window app
        NSWindow.allowsAutomaticWindowTabbing = false
        automation.start()
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        automation.stop()
        taskStore.pauseActiveTaskAndSave()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct ClipTimerApp: App {
    @StateObject private var beaconPresence = BeaconPresenceManager()
    @Environment(\.openWindow) private var openWindow
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    private var store: TaskStore { appDelegate.taskStore }

    private func window(withIdentifier identifier: String) -> NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue == identifier }
    }
    
    // Function to handle paste command based on active window
    private func handlePasteCommand() {
        // Check which window is currently active
        guard let keyWindow = NSApp.keyWindow else {
            // If no key window, default to main window behavior
            store.replaceTasksFromClipboard()
            return
        }
        
        // Check if the active window is the task editor
        if keyWindow.identifier?.rawValue == "task-editor" {
            // For task editor window, we need to send the paste event to the focused text editor
            // This will be handled by the TextEditor's native paste functionality
            keyWindow.firstResponder?.tryToPerform(#selector(NSText.paste(_:)), with: nil)
        } else {
            // For main window or other windows, use the normal behavior
            store.replaceTasksFromClipboard()
        }
    }
    
    // Function to handle copy command based on active window
    private func handleCopyCommand() {
        // Check which window is currently active
        guard let keyWindow = NSApp.keyWindow else {
            // If no key window, default to main window behavior
            store.copySummaryToClipboard()
            return
        }
        
        // Check if the active window is the task editor
        if keyWindow.identifier?.rawValue == "task-editor" {
            // For task editor window, we need to send the copy event to the focused text editor
            // This will be handled by the TextEditor's native copy functionality
            keyWindow.firstResponder?.tryToPerform(#selector(NSText.copy(_:)), with: nil)
        } else {
            // For main window or other windows, use the normal behavior
            store.copySummaryToClipboard()
        }
    }
    
    // Function to handle cut command based on active window
    private func handleCutCommand() {
        // Check which window is currently active
        guard let keyWindow = NSApp.keyWindow else {
            // If no key window, default to main window behavior
            store.cutAllTasks()
            return
        }
        
        // Check if the active window is the task editor
        if keyWindow.identifier?.rawValue == "task-editor" {
            // For task editor window, we need to send the cut event to the focused text editor
            // This will be handled by the TextEditor's native cut functionality
            keyWindow.firstResponder?.tryToPerform(#selector(NSText.cut(_:)), with: nil)
        } else {
            // For main window or other windows, use the normal behavior
            store.cutAllTasks()
        }
    }

    var body: some Scene {
        Window("ClipTimer", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(beaconPresence)
                .frame(
                    minWidth: 380, idealWidth: 380,
                    minHeight: 540, idealHeight: 540
                ).onAppear {
                    // Center window on screen when app launches
                    window(withIdentifier: "main")?.center()
                }
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 380, height: 540)
        .commands {
            CommandGroup(replacing: .help) {
                Button("ClipTimer Help") {
                    openWindow(id: "help")
                }
            }
            CommandGroup(replacing: .pasteboard) {
                Button("Cut all tasks") {
                    handleCutCommand()
                }
                .keyboardShortcut("x")
                
                Button("Paste tasks (replace)") {
                    handlePasteCommand()
                }
                .keyboardShortcut("v")

                Button("Paste tasks (append)") {
                    store.addTasksFromClipboard()
                }
                .keyboardShortcut("V", modifiers: [.command, .shift])

                Divider()

                Button("Copy tasks with times") {
                    handleCopyCommand()
                }
                .keyboardShortcut("c")                     
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") {
                    NSApp.keyWindow?.undoManager?.undo()
                }
                .keyboardShortcut("z")
                
                Button("Redo") {
                    NSApp.keyWindow?.undoManager?.redo()
                }
                .keyboardShortcut("Z", modifiers: [.command, .shift])
            }

            CommandMenu("Timer") {
                Button("Pause active task") {
                    store.pauseActiveTask(trigger: "Timer menu or Cmd-P")
                }
                .keyboardShortcut("p")
                Button("Restart last paused task") {
                    store.restartLastPausedTask(trigger: "Timer menu or Cmd-R")
                }
                .keyboardShortcut("r")
            }
            

        }
        // Help window
        Window("ClipTimer Help", id: "help") {
            HelpWindow()
        }
        .defaultSize(width: 540, height: 540)
        
        // Task Editor window
        Window("Task Editor", id: "task-editor") {
            TaskEditorWindow()
                .environmentObject(store)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 380, height: 250)
        .keyboardShortcut("e", modifiers: .command)

        Settings {
            TabView {
                AutomationSettings(server: appDelegate.automation)
                    .tabItem { Label("Automation", systemImage: "network") }
                BeaconSettings(manager: beaconPresence)
                    .tabItem { Label("Beacon", systemImage: "dot.radiowaves.left.and.right") }
            }
        }

        // Menu bar timer display with context menu
        MenuBarExtra {
            Button("Copy tasks with times") {
                store.copySummaryToClipboard()
            }
            SettingsLink()
            Divider()
            Button("Open main window") {
                // Find and restore main window or create new one
                if let win = window(withIdentifier: "main") {
                    if win.isMiniaturized {
                        win.deminiaturize(nil)
                    }
                    win.makeKeyAndOrderFront(nil)
                    NSApp.activate(ignoringOtherApps: true)

                } else {
                    openWindow(id: "main")
                }
            }
        } label: {
            TimerMenuBarIcon(store: store)
        }
        .menuBarExtraStyle(.menu)
    }
}

private struct TimerMenuBarIcon: View {
    @ObservedObject var store: TaskStore

    var body: some View {
        Image(systemName: store.menuBarIconName)
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 6)
    }
}

#Preview {
    ContentView()
        .environmentObject(TaskStore())
        .environmentObject(BeaconPresenceManager(initialState: .searching, startScanning: false))
        .frame(width: 380, height: 540)
}
