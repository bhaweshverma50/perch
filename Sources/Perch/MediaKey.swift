import Foundation

/// The volume keys Perch owns. Decoded from an NX_SYSDEFINED (type 14) subtype-8 event's
/// data1 field: high word = NX_KEYTYPE_*, next byte = key state (0xA down / 0xB up).
enum MediaKey: Equatable {
    case soundUp, soundDown, mute
    case brightnessUp, brightnessDown

    static func decode(data1: Int) -> MediaKey? {
        let keyCode = (data1 & 0xFFFF0000) >> 16
        let keyState = (data1 & 0x0000FF00) >> 8
        guard keyState == 0x0A else { return nil }  // act on key-DOWN only
        switch keyCode {
        case 0:  return .soundUp         // NX_KEYTYPE_SOUND_UP
        case 1:  return .soundDown       // NX_KEYTYPE_SOUND_DOWN
        case 7:  return .mute            // NX_KEYTYPE_MUTE
        case 2:  return .brightnessUp    // NX_KEYTYPE_BRIGHTNESS_UP
        case 3:  return .brightnessDown  // NX_KEYTYPE_BRIGHTNESS_DOWN
        default: return nil
        }
    }
}
