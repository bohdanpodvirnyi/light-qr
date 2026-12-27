import os

enum ScanTiming {
    // Static event names only. Never record scanned content.
    static let events = OSSignposter(subsystem: "com.bohdanpodvirnyi.lightqrapp", category: .pointsOfInterest)
}
