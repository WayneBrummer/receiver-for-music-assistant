import CoreAudio
import Foundation

/// Notifies when the macOS default output device changes (AirPods connect, headphones
/// unplugged, a new output picked in Control Center).
@MainActor
final class OutputDeviceWatcher {
    var onChange: (() -> Void)?
    private var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private var listener: AudioObjectPropertyListenerBlock?
    private var debounce: Task<Void, Never>?

    init() {
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.changed() }
        }
        listener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
    }

    private func changed() {
        // Bluetooth devices often flip the default output twice while connecting.
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.onChange?()
        }
    }
}
