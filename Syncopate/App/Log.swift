import os

extension Logger {
    /// Shared unified-log handle; Settings → Copy diagnostics reads this subsystem back.
    static let app = Logger(subsystem: "com.syncopate.app", category: "app")
}
