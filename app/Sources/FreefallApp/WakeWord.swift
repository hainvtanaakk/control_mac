import AppKit
import AVFoundation
import FreefallCore
import Speech

/// Appends one line to ~/Library/Logs/Freefall/wake.log (what the "OK Mac"
/// listener did and heard), for troubleshooting.
func wakeLog(_ format: String, _ args: CVarArg...) {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Freefall")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("wake.log")
    let line = "\(Date()) " + String(format: format, arguments: args) + "\n"
    if let h = try? FileHandle(forWritingTo: url) {
        h.seekToEndOfFile()
        h.write(Data(line.utf8))
        try? h.close()
    } else {
        try? line.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Hands-free talk: listens for "OK Mac" with Apple's speech recognizer, on
/// this Mac when the language supports it, then takes the words that follow as
/// one request. The request is sent as text, so no speech-to-text key is needed.
///
/// The microphone stays open while this is on. Recognition runs on this Mac
/// whenever the chosen language has an on-device model (`requiresOnDevice`);
/// otherwise Apple's servers transcribe the audio.
final class WakeWordListener {
    /// The words after "OK Mac", once the speaker pauses.
    var onCommand: (String) -> Void = { _ in }
    /// "OK Mac" was heard; a command may follow.
    var onWake: () -> Void = {}
    /// "OK Mac" was heard but no request followed in time.
    var onSleep: () -> Void = {}
    /// "Hide Hide" or "Quit Quit" was said (no "OK Mac" needed).
    var onControl: (WakePhrase.Control) -> Void = { _ in }
    /// Something went wrong (permission, no microphone); shown to the user.
    var onProblem: (String) -> Void = { _ in }
    /// True while another part of the app uses the microphone (push to talk,
    /// Live); heard speech is ignored then.
    var isBusy: () -> Bool = { false }

    /// Pause after the last word before the command is sent.
    var silence: TimeInterval = 1.3
    /// How long to wait for a command after "OK Mac" alone.
    var wakeWindow: TimeInterval = 6

    private(set) var running = false
    private(set) var localeID = "en-US"
    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var awake = false
    private var pending = ""
    private var timer: Timer?
    private var recycle: Timer?

    /// Ask for permission once, then listen until `stop()`.
    func start(locale: String) {
        localeID = locale
        guard !running else { restartRecognition(); return }
        wakeLog("start (%@)", locale)
        SFSpeechRecognizer.requestAuthorization { status in
            wakeLog("speech authorization %d", status.rawValue)
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.onProblem("Allow Speech Recognition for Freefall in System Settings > Privacy & Security to use \"OK Mac\".")
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async {
                        guard ok else {
                            self.onProblem("Allow the Microphone for Freefall in System Settings > Privacy & Security to use \"OK Mac\".")
                            return
                        }
                        self.begin()
                    }
                }
            }
        }
    }

    func stop() {
        guard running else { return }
        wakeLog("stop")
        running = false
        timer?.invalidate()
        recycle?.invalidate()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        endRecognition()
    }

    private func begin() {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onProblem("No microphone for \"OK Mac\".")
            return
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.lock()
            let r = self.request
            self.lock.unlock()
            r?.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            onProblem("The microphone did not start for \"OK Mac\": \(error.localizedDescription)")
            return
        }
        running = true
        wakeLog("microphone open, %.0f Hz", format.sampleRate)
        restartRecognition()
    }

    private func endRecognition() {
        lock.lock()
        request?.endAudio()
        request = nil
        lock.unlock()
        task?.cancel()
        task = nil
    }

    /// A fresh recognition: forgets the transcript so far. Also run every
    /// 50 s, since a recognition task is not meant to run for long.
    private func restartRecognition() {
        guard running else { return }
        endRecognition()
        timer?.invalidate()
        awake = false
        pending = ""
        generation += 1
        let gen = generation

        let rec = SFSpeechRecognizer(locale: Locale(identifier: localeID)) ?? SFSpeechRecognizer()
        recognizer = rec
        guard let rec, rec.isAvailable else {
            onProblem("Speech recognition is not available for \(localeID) right now.")
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                if self?.generation == gen { self?.restartRecognition() }
            }
            return
        }
        wakeLog("listening (%@, on device: %@)", localeID, rec.supportsOnDeviceRecognition ? "yes" : "no")
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.taskHint = .search
        lock.lock()
        request = req
        lock.unlock()
        task = rec.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.generation == gen else { return }
                if let result { self.heard(result.bestTranscription.formattedString) }
                if let error { wakeLog("recognition ended: %@", error.localizedDescription) }
                if error != nil || result?.isFinal == true {
                    // Ended (silence, time limit or error): send what was
                    // waiting, then listen again.
                    self.finish(gen)
                }
            }
        }
        recycle?.invalidate()
        recycle = Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { [weak self] _ in
            guard let self, self.generation == gen, !self.awake else { return }
            self.restartRecognition()
        }
    }

    private func heard(_ transcript: String) {
        wakeLog("heard \"%@\"", transcript)
        if let control = WakePhrase.control(in: transcript) {
            wakeLog("control %@", control.rawValue)
            restartRecognition()  // forget the words, so it fires once
            onControl(control)
            return
        }
        guard !isBusy() else { return }
        guard let command = WakePhrase.command(in: transcript) else { return }
        if !awake {
            awake = true
            NSSound(named: "Tink")?.play()
            onWake()
        }
        guard command != pending || timer == nil else { return }
        pending = command
        let gen = generation
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: command.isEmpty ? wakeWindow : silence, repeats: false) { [weak self] _ in
            self?.finish(gen)
        }
    }

    private func finish(_ gen: Int) {
        guard gen == generation else { return }
        timer?.invalidate()
        timer = nil
        let command = pending
        let wasAwake = awake
        wakeLog("finish: awake %@, command \"%@\", busy %@", wasAwake ? "yes" : "no", command, isBusy() ? "yes" : "no")
        restartRecognition()
        guard wasAwake else { return }
        if !command.isEmpty, !isBusy() {
            NSSound(named: "Pop")?.play()
            onCommand(command)
        } else {
            onSleep()
        }
    }
}
