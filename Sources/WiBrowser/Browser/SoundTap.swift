import AVFoundation
import CoreAudio
import Synchronization

/// 소리 한 조각. 만든 뒤에는 바꾸지 않는다.
struct Sound: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

/// 자막으로 옮길 소리가 나오는 곳. 시험에서는 녹음한 소리로 바꿔 끼운다.
@MainActor
protocol SoundSource: AnyObject {
    var sound: AsyncStream<Sound> { get }
    /// 소리를 내는 프로세스를 따라간다. 자주 불러도 된다.
    func follow(_ process: pid_t) throws
    /// 앞서 물은 뒤로 조용하지 않은 소리가 있었는지.
    func heardSomething() -> Bool
    func stop()
}

/// 이 브라우저의 웹이 내는 소리만 받는다. 다른 앱의 소리와 마이크는 듣지 않고, 나는 소리도 바꾸지 않는다.
@MainActor
final class SoundTap: SoundSource {
    let sound: AsyncStream<Sound>
    private let output: AsyncStream<Sound>.Continuation
    private let heard = Atomic(false)
    private let queue = DispatchQueue(label: "wi.sound-tap", qos: .userInitiated)
    /// 지금 듣는 프로세스와 스피커. 둘 중 하나가 바뀌면 새로 만든다.
    private var source: (process: AudioObjectID, speaker: String)?
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var reader: AudioDeviceIOProcID?

    init() {
        // 받아 적는 쪽이 밀려도 끝없이 쌓지 않는다.
        (sound, output) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(2000))
    }

    func heardSomething() -> Bool { heard.exchange(false, ordering: .relaxed) }

    func follow(_ process: pid_t) throws {
        // 소리를 낸 적이 없는 프로세스는 아직 목록에 없다.
        guard let object = Self.object(for: process), let speaker = Self.speaker() else { return close() }
        if let source, source == (object, speaker) { return }
        close()
        do { try open(object, speaker) } catch {
            close()
            throw error
        }
        source = (object, speaker)
    }

    func stop() {
        close()
        output.finish()
    }

    private func open(_ process: AudioObjectID, _ speaker: String) throws {
        let description = CATapDescription(monoMixdownOfProcesses: [process])
        description.name = "wi-browser 자막"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap))
        var layout = AudioStreamBasicDescription()
        try check(Self.read(tap, kAudioTapPropertyFormat, &layout))
        guard let format = AVAudioFormat(streamDescription: &layout) else { throw Problem(code: 0) }
        try check(AudioHardwareCreateAggregateDevice([
            kAudioAggregateDeviceNameKey: "wi-browser 자막", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: speaker, kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true, kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: speaker]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ] as CFDictionary, &device))
        try check(AudioDeviceCreateIOProcIDWithBlock(&reader, device, queue, Self.receive(format, output, heard: { [weak self] in self?.heard.store(true, ordering: .relaxed) })))
        try check(AudioDeviceStart(device, reader))
    }

    /// 소리 스레드에서 돈다. 받은 자리는 곧 다시 쓰이므로 옮겨 담는다.
    private nonisolated static func receive(
        _ format: AVAudioFormat, _ output: AsyncStream<Sound>.Continuation, heard: @escaping @Sendable () -> Void
    ) -> AudioDeviceIOBlock {
        { _, input, _, _, _ in
            guard let borrowed = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input), borrowed.frameLength > 0,
                let copy = borrowed.copy() as? AVAudioPCMBuffer
            else { return }
            if let samples = copy.floatChannelData?[0], (0..<Int(copy.frameLength)).contains(where: { abs(samples[$0]) > 0.0001 }) { heard() }
            output.yield(Sound(buffer: copy))
        }
    }

    private func close() {
        if let reader {
            AudioDeviceStop(device, reader)
            AudioDeviceDestroyIOProcID(device, reader)
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        (reader, source) = (nil, nil)
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    struct Problem: LocalizedError {
        let code: OSStatus
        var errorDescription: String? { "브라우저의 소리를 받지 못했습니다(\(code)). 시스템 설정에서 WiBrowser의 시스템 오디오 녹음을 허용했는지 확인해 주세요." }
    }
    private func check(_ code: OSStatus) throws { if code != noErr { throw Problem(code: code) } }

    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: inout T) -> OSStatus {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
    }

    static func object(for process: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var process = process, found = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let code = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &process, &size, &found)
        return code == noErr && found != kAudioObjectUnknown ? found : nil
    }

    private static func speaker() -> String? {
        var speaker = AudioObjectID(kAudioObjectUnknown), name: Unmanaged<CFString>?
        guard read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, &speaker) == noErr,
            read(speaker, kAudioDevicePropertyDeviceUID, &name) == noErr
        else { return nil }
        return name?.takeRetainedValue() as String?
    }
}
