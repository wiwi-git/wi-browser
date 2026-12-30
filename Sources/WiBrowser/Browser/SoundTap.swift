import AVFoundation
import CoreAudio
import Synchronization

/// 소리 한 조각. 만든 뒤에는 바꾸지 않는다.
struct Sound: @unchecked Sendable {
    /// 밀렸을 때 쌓아 둘 조각의 수. 한 조각은 0.01초쯤이다.
    static let most = 2000
    let buffer: AVAudioPCMBuffer
}

/// 자막으로 옮길 소리가 나오는 곳. 시험에서는 녹음한 소리로 바꿔 끼운다.
protocol SoundSource: Sendable {
    var sound: AsyncStream<Sound> { get }
    /// 소리를 내는 프로세스를 따라간다. 자주 불러도 된다. 듣고 있으면 참이다.
    func follow(_ process: pid_t) async throws -> Bool
    /// 앞서 물은 뒤로 조용하지 않은 소리가 있었는지.
    func heardSomething() async -> Bool
    func stop() async
}

/// 이 브라우저의 웹이 내는 소리만 받는다. 다른 앱의 소리와 마이크는 듣지 않고, 나는 소리도 바꾸지 않는다.
/// Core Audio의 호출은 오래 걸릴 수 있어 전용 큐에서 한다.
actor SoundTap: SoundSource {
    let sound: AsyncStream<Sound>
    private let output: AsyncStream<Sound>.Continuation
    private let heard = Heard()
    private let control = DispatchSerialQueue(label: "wi.sound-control")
    private let queue = DispatchQueue(label: "wi.sound-tap", qos: .userInitiated)
    /// 지금 듣는 프로세스와 소리의 꼴. 둘 중 하나가 바뀌면 새로 만든다.
    private var source: (process: AudioObjectID, format: AVAudioFormat)?
    private var isStopped = false
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var reader: AudioDeviceIOProcID?

    nonisolated var unownedExecutor: UnownedSerialExecutor { control.asUnownedSerialExecutor() }

    init() {
        // 받아 적는 쪽이 밀려도 끝없이 쌓지 않는다.
        (sound, output) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(Sound.most))
    }

    func heardSomething() -> Bool { heard.flag.exchange(false, ordering: .relaxed) }

    func follow(_ process: pid_t) throws -> Bool {
        // 소리를 낸 적이 없는 프로세스는 아직 목록에 없다. 멈춘 뒤에 늦게 온 부름은 버린다.
        guard !isStopped, let object = Self.object(for: process) else {
            close()
            return false
        }
        if let source, source.process == object, try format() == source.format { return true }
        close()
        do { try open(object) } catch {
            close()
            throw error
        }
        return true
    }

    func stop() {
        isStopped = true
        close()
        output.finish()
    }

    private func format() throws -> AVAudioFormat {
        var layout = AudioStreamBasicDescription()
        try check(Self.read(tap, kAudioTapPropertyFormat, &layout))
        guard let format = AVAudioFormat(streamDescription: &layout) else { throw Problem(code: 0) }
        return format
    }

    private func open(_ process: AudioObjectID) throws {
        let description = CATapDescription(monoMixdownOfProcesses: [process])
        description.name = "wi browser 자막"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap))
        let format = try format()
        try check(AudioHardwareCreateAggregateDevice(Self.composition(description.uuid) as CFDictionary, &device))
        try check(AudioDeviceCreateIOProcIDWithBlock(&reader, device, queue, Self.receive(format, output, heard)))
        try check(AudioDeviceStart(device, reader))
        source = (process, format)
    }

    /// 탭만 담는다. 스피커를 함께 담으면 마이크가 달린 헤드셋에서 마이크까지 열린다.
    /// `TapAutoStart`는 첫 소리가 날 때까지 시작을 붙잡으므로 쓰지 않는다.
    static func composition(_ tap: UUID) -> [String: Any] {
        [
            kAudioAggregateDeviceNameKey: "wi browser 자막", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false, kAudioAggregateDeviceSubDeviceListKey: [String](),
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tap.uuidString, kAudioSubTapDriftCompensationKey: true] as [String: Any]],
        ]
    }

    private final class Heard: Sendable { let flag = Atomic(false) }

    /// 소리 스레드에서 돈다. 받은 자리는 곧 다시 쓰이므로 옮겨 담는다.
    private nonisolated static func receive(
        _ format: AVAudioFormat, _ output: AsyncStream<Sound>.Continuation, _ heard: Heard
    ) -> AudioDeviceIOBlock {
        { _, input, _, _, _ in
            guard let borrowed = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input), borrowed.frameLength > 0,
                let copy = borrowed.copy() as? AVAudioPCMBuffer
            else { return }
            if let samples = copy.floatChannelData?[0], (0..<Int(copy.frameLength)).contains(where: { abs(samples[$0]) > 0.0001 }) { heard.flag.store(true, ordering: .relaxed) }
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
        var errorDescription: String? { "브라우저의 소리를 받지 못했습니다(\(code)). 자막을 다시 켜 보고, 그래도 안 되면 시스템 설정에서 wi browser의 시스템 오디오 녹음을 허용했는지 확인해 주세요." }
    }
    private func check(_ code: OSStatus) throws { if code != noErr { throw Problem(code: code) } }

    private nonisolated static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: inout T) -> OSStatus {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
    }

    nonisolated static func object(for process: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var process = process, found = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let code = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &process, &size, &found)
        return code == noErr && found != kAudioObjectUnknown ? found : nil
    }
}
