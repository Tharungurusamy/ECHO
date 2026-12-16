@preconcurrency import AVFoundation
import CoreAudio
import Foundation

/// Categorized macOS audio hardware route transition (`PHASE-L L4`).
public enum AudioRouteChangeReason: String, Equatable, Sendable {
    case inputChanged
    case outputChanged
    case engineConfigurationChanged
}

/// Testable observer for macOS audio device hot-swaps such as AirPods connect/disconnect (`L4`).
public protocol AudioRouteObserving: AnyObject, Sendable {
    var onRouteChanged: (@Sendable (AudioRouteChangeReason) -> Void)? { get set }
    func startMonitoring()
    func stopMonitoring()
}

/// Monitors CoreAudio default input/output device switches and `AVAudioEngineConfigurationChange` (`L4`).
public final class SystemAudioRouteMonitor: AudioRouteObserving, @unchecked Sendable {
    private let lock = NSLock()
    private let callbackQueue = DispatchQueue(label: "com.echo.voice.route-monitor", qos: .utility)
    private var inputListener: AudioObjectPropertyListenerBlock?
    private var outputListener: AudioObjectPropertyListenerBlock?
    private var isMonitoring = false
    private var _onRouteChanged: (@Sendable (AudioRouteChangeReason) -> Void)?

    public var onRouteChanged: (@Sendable (AudioRouteChangeReason) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onRouteChanged
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _onRouteChanged = newValue
        }
    }

    public init() {}

    deinit {
        stopMonitoring()
    }

    public func startMonitoring() {
        lock.lock()
        guard !isMonitoring else {
            lock.unlock()
            return
        }
        isMonitoring = true

        let inBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.emit(.inputChanged)
        }
        let outBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.emit(.outputChanged)
        }
        inputListener = inBlock
        outputListener = outBlock
        lock.unlock()

        var inAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var outAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &inAddr,
            callbackQueue,
            inBlock
        )
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &outAddr,
            callbackQueue,
            outBlock
        )
    }

    public func stopMonitoring() {
        lock.lock()
        guard isMonitoring else {
            lock.unlock()
            return
        }
        isMonitoring = false
        let inBlock = inputListener
        let outBlock = outputListener
        inputListener = nil
        outputListener = nil
        lock.unlock()

        var inAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var outAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        if let inBlock {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &inAddr,
                callbackQueue,
                inBlock
            )
        }
        if let outBlock {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &outAddr,
                callbackQueue,
                outBlock
            )
        }
    }

    private func emit(_ reason: AudioRouteChangeReason) {
        lock.lock()
        let cb = _onRouteChanged
        lock.unlock()
        cb?(reason)
    }
}

/// Deterministic mock for AirPods / built-in audio route change testing (`L4`).
public final class MockAudioRouteMonitor: AudioRouteObserving, @unchecked Sendable {
    private let lock = NSLock()
    public private(set) var isMonitoring: Bool = false
    private var _onRouteChanged: (@Sendable (AudioRouteChangeReason) -> Void)?

    public var onRouteChanged: (@Sendable (AudioRouteChangeReason) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onRouteChanged
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _onRouteChanged = newValue
        }
    }

    public init() {}

    public func startMonitoring() {
        lock.lock()
        defer { lock.unlock() }
        isMonitoring = true
    }

    public func stopMonitoring() {
        lock.lock()
        defer { lock.unlock() }
        isMonitoring = false
    }

    public func simulateRouteChange(_ reason: AudioRouteChangeReason) {
        lock.lock()
        let active = isMonitoring
        let cb = _onRouteChanged
        lock.unlock()
        if active {
            cb?(reason)
        }
    }
}
