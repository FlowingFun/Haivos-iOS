import AVFoundation
import NaturalLanguage
import SwiftUI

@MainActor @Observable
final class ReplyReader: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var current: String?
    @ObservationIgnored private var voice: AVSpeechSynthesizer?
    @ObservationIgnored private var active: ObjectIdentifier?

    func toggle(id: String, text: String) {
        let wasReading = current == id
        stop()
        guard !wasReading, !text.trimmed.isEmpty else { return }
        let speech = AVSpeechSynthesizer()
        speech.delegate = self
        let phrase = AVSpeechUtterance(string: text)
        if let language = NLLanguageRecognizer.dominantLanguage(for: String(text.prefix(400))) {
            phrase.voice = AVSpeechSynthesisVoice(language: language.rawValue)
        }
        active = ObjectIdentifier(phrase)
        current = id
        voice = speech
        speech.speak(phrase)
    }

    func stop() {
        active = nil
        current = nil
        voice?.stopSpeaking(at: .immediate)
        voice = nil
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finished(ObjectIdentifier(utterance))
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finished(ObjectIdentifier(utterance))
    }

    private nonisolated func finished(_ id: ObjectIdentifier) {
        Task { @MainActor [weak self] in
            guard let self, self.active == id else { return }
            self.active = nil
            self.current = nil
            self.voice = nil
        }
    }
}
