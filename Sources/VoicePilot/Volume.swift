import AudioToolbox
import CoreAudio

/// The Mac's output volume through Core Audio: works from any thread, no permission needed.
enum Volume {
  static func device() -> AudioObjectID {
    var id = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                          mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
    return id
  }

  private static func address(_ selector: AudioObjectPropertySelector, _ element: UInt32 = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
  }

  /// Most built-in speakers expose one "virtual main" volume; some devices only per-channel ones.
  static func get() -> Float {
    let dev = device()
    var v: Float32 = 0
    var size = UInt32(MemoryLayout<Float32>.size)
    var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    if AudioObjectHasProperty(dev, &a), AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &v) == noErr { return v }
    for ch: UInt32 in [0, 1] {
      var c = address(kAudioDevicePropertyVolumeScalar, ch)
      if AudioObjectHasProperty(dev, &c), AudioObjectGetPropertyData(dev, &c, 0, nil, &size, &v) == noErr { return v }
    }
    return 0.5
  }

  static func set(_ level: Float) {
    let dev = device()
    var v = Float32(max(0, min(1, level)))
    let size = UInt32(MemoryLayout<Float32>.size)
    var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    if AudioObjectHasProperty(dev, &a), AudioObjectSetPropertyData(dev, &a, 0, nil, size, &v) == noErr { return }
    for ch: UInt32 in [0, 1, 2] {
      var c = address(kAudioDevicePropertyVolumeScalar, ch)
      if AudioObjectHasProperty(dev, &c) { AudioObjectSetPropertyData(dev, &c, 0, nil, size, &v) }
    }
  }

  static func muted() -> Bool {
    let dev = device()
    var m: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    var a = address(kAudioDevicePropertyMute)
    guard AudioObjectHasProperty(dev, &a), AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &m) == noErr else { return false }
    return m != 0
  }

  static func setMuted(_ on: Bool) {
    let dev = device()
    var m: UInt32 = on ? 1 : 0
    var a = address(kAudioDevicePropertyMute)
    if AudioObjectHasProperty(dev, &a) { AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m) }
  }
}
