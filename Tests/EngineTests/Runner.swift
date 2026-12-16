import Foundation
import Testing

/// Runs the Swift Testing suites with `swift run engine-tests` (see Package.swift for why not `swift test`).
@main
struct Runner {
    static func main() async {
        let code: CInt = await __swiftPMEntryPoint()
        exit(code)
    }
}
