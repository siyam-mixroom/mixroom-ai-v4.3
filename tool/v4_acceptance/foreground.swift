import AppKit
import ApplicationServices
import Foundation

// Flutter's foreground integration driver needs frames even if the last test
// window closed minimized. Only touch a descendant of this evaluation process.
let root = Int32(CommandLine.arguments[1])!
let executable = URL(fileURLWithPath: CommandLine.arguments[2]).resolvingSymlinksInPath().path
while getppid() == root {
    for app in NSWorkspace.shared.runningApplications where
        app.executableURL?.resolvingSymlinksInPath().path == executable {
        var parent = app.processIdentifier
        while parent > 1 && parent != root {
            var info = proc_bsdinfo()
            guard proc_pidinfo(parent, PROC_PIDTBSDINFO, 0, &info,
                               Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { break }
            parent = Int32(info.pbi_ppid)
        }
        guard parent == root else { continue }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
           let windows = value as? [AXUIElement] {
            for window in windows {
                var minimized: CFTypeRef?
                AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized)
                if minimized as? Bool == true {
                    AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                    AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                }
            }
        }
    }
    Thread.sleep(forTimeInterval: 2)
}
