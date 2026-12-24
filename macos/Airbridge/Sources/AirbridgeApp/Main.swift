import Foundation

/// The entry point. A permission check (see `PermissionProbe`) must answer
/// before SwiftUI, the single-instance guard or any service starts.
@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains(PermissionProbe.argument) {
            exit(PermissionProbe.readInThisProcess().exitCode)
        }
        AirbridgeApp.main()
    }
}
