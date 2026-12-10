import AppKit

let appVersion = "1.0"

func argumentValue(after flag: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

if CommandLine.arguments.contains("--version") {
    print("Photo Triage \(appVersion)")
    exit(0)
}

if CommandLine.arguments.contains("--self-test") {
    // Headless: exercises naming, moves, undo and settings against temporary fixtures.
    exit(SelfTest.run(workDirectory: argumentValue(after: "--test-dir")))
}

let application = NSApplication.shared
let appDelegate = AppDelegate()
if CommandLine.arguments.contains("--ui-test") {
    guard let dir = argumentValue(after: "--ui-test") else {
        FileHandle.standardError.write("--ui-test needs a work directory\n".data(using: .utf8)!)
        exit(2)
    }
    appDelegate.uiTestDirectory = dir
}
application.delegate = appDelegate
application.setActivationPolicy(.regular)
application.run()
