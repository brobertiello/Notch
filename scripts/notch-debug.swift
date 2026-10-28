#!/usr/bin/env swift
// Drives a DEBUG build of Notch from the shell. See NotchApp/App/DebugControl.swift.
// Usage: scripts/notch-debug.swift open | close | toggle | peek | tab:settings | disable:media | simulate:0 | clear
import Foundation

guard CommandLine.arguments.count > 1 else {
    print("usage: notch-debug.swift <command> [<command> …]")
    exit(1)
}
for command in CommandLine.arguments.dropFirst() {
    DistributedNotificationCenter.default().postNotificationName(
        .init("com.brobertiello.notch.debug"), object: command, userInfo: nil, deliverImmediately: true)
}
RunLoop.current.run(until: Date().addingTimeInterval(0.1))
