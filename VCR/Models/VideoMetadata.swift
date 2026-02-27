import Foundation
import CoreGraphics

struct VideoMetadata: Sendable {
    let videoCodec: String?
    let audioCodec: String?
    let resolution: CGSize?
    let duration: TimeInterval?
    let bitrate: Int64?
    let frameRate: Double?
    let totalFrames: Int?
    let audioChannels: Int?
    let audioSampleRate: Double?
    let containerFormat: String?
}
