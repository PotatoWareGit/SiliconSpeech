import Foundation
import SwiftData

@Model
final class Dictation {
    var date: Date
    var text: String
    /// Seconds of speech.
    var duration: TimeInterval
    /// Seconds between the end of speech and the finished text.
    var delay: TimeInterval
    var modelName: String
    /// Name of the app the text went to.
    var appName: String?

    init(date: Date = .now, text: String, duration: TimeInterval, delay: TimeInterval, modelName: String, appName: String?) {
        self.date = date
        self.text = text
        self.duration = duration
        self.delay = delay
        self.modelName = modelName
        self.appName = appName
    }
}

enum HistoryStore {
    @MainActor static let container: ModelContainer = {
        let folder = URL.applicationSupportDirectory.appending(path: "SiliconSpeech")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let configuration = ModelConfiguration(url: folder.appending(path: "History.store"))
        if let container = try? ModelContainer(for: Dictation.self, configurations: configuration) { return container }
        // An unreadable history shouldn't stop dictation. Keep the file and work without it.
        return try! ModelContainer(for: Dictation.self, configurations: .init(isStoredInMemoryOnly: true))
    }()
}
