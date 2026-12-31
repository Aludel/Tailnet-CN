import AppKit

// Observe the copy launched on an isolated runner. Do not automate Finder or the user's app.
guard let pid = Int32(CommandLine.arguments[1]) else { exit(1) }
func waitUntil(_ condition: () -> Bool) -> Bool {
    let until = Date().addingTimeInterval(20)
    while Date() < until {
        if condition() { return true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    }
    return false
}

guard waitUntil({ NSRunningApplication(processIdentifier: pid)?.isFinishedLaunching == true }),
      let app = NSRunningApplication(processIdentifier: pid),
      app.bundleIdentifier == "org.tailnetcn.panel" else {
    print("The packaged panel did not finish launching.")
    exit(1)
}
RunLoop.current.run(until: Date().addingTimeInterval(2))
guard !app.isTerminated, app.terminate(), waitUntil({ app.isTerminated }) else {
    print("The packaged panel could not quit normally.")
    exit(1)
}
print("Packaged macOS app launched and quit successfully.")
