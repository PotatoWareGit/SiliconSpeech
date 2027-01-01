import Foundation
import Observation

/// User settings, saved as they change.
@MainActor @Observable
final class AppSettings {
    private struct Values: Codable {
        var hotkey = Hotkey.standard
        var activation = ActivationMode.automatic
        var microphoneID: String?
        var language: String?
        var shortClipLanguage = Languages.systemLanguage
        var removesFillers = true
        var showsPreview = true
        var playsSounds = true
        var insertion = InsertionMethod.paste
        var addsSpace = true
        var savesHistory = true
        var modelRepository = ModelCatalog.defaultRepository
        var precision = ComputePrecision.automatic
        /// Minutes without dictation before the model leaves memory. `nil` keeps it loaded.
        var unloadMinutes: Int?
        var rules: [ReplacementRule] = []
        var finishedSetup = false

        init() {}

        /// Settings written by an older version lack newer keys, which then keep their defaults.
        init(from decoder: Decoder) throws {
            self.init()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
                if let stored = try? container.decode(T.self, forKey: key) { value = stored }
            }
            read(.hotkey, &hotkey); read(.activation, &activation); read(.microphoneID, &microphoneID)
            read(.language, &language)
            // "No language" is a choice here, so an absent value can't fall back to the default.
            if container.contains(.finishedSetup) {
                shortClipLanguage = try? container.decode(String.self, forKey: .shortClipLanguage)
            }
            read(.removesFillers, &removesFillers); read(.showsPreview, &showsPreview)
            read(.playsSounds, &playsSounds); read(.insertion, &insertion); read(.addsSpace, &addsSpace)
            read(.savesHistory, &savesHistory); read(.modelRepository, &modelRepository)
            read(.precision, &precision); read(.unloadMinutes, &unloadMinutes); read(.rules, &rules)
            read(.finishedSetup, &finishedSetup)
        }
    }

    private static let key = "settings"
    private let defaults: UserDefaults
    private var values: Values {
        didSet { defaults.set(try? JSONEncoder().encode(values), forKey: Self.key) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        values = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Values.self, from: $0) } ?? Values()
    }

    var hotkey: Hotkey { get { values.hotkey } set { values.hotkey = newValue } }
    var activation: ActivationMode { get { values.activation } set { values.activation = newValue } }
    var microphoneID: String? { get { values.microphoneID } set { values.microphoneID = newValue } }
    var language: String? { get { values.language } set { values.language = newValue } }
    var shortClipLanguage: String? { get { values.shortClipLanguage } set { values.shortClipLanguage = newValue } }
    var removesFillers: Bool { get { values.removesFillers } set { values.removesFillers = newValue } }
    var showsPreview: Bool { get { values.showsPreview } set { values.showsPreview = newValue } }
    var playsSounds: Bool { get { values.playsSounds } set { values.playsSounds = newValue } }
    var insertion: InsertionMethod { get { values.insertion } set { values.insertion = newValue } }
    var addsSpace: Bool { get { values.addsSpace } set { values.addsSpace = newValue } }
    var savesHistory: Bool { get { values.savesHistory } set { values.savesHistory = newValue } }
    var modelRepository: String { get { values.modelRepository } set { values.modelRepository = newValue } }
    var precision: ComputePrecision { get { values.precision } set { values.precision = newValue } }
    var unloadMinutes: Int? { get { values.unloadMinutes } set { values.unloadMinutes = newValue } }
    var rules: [ReplacementRule] { get { values.rules } set { values.rules = newValue } }
    var finishedSetup: Bool { get { values.finishedSetup } set { values.finishedSetup = newValue } }
}
