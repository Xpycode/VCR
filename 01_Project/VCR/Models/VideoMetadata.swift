import Foundation
import CoreGraphics

struct VideoMetadata: Sendable, Equatable {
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

    static func == (lhs: VideoMetadata, rhs: VideoMetadata) -> Bool {
        lhs.videoCodec == rhs.videoCodec
            && lhs.audioCodec == rhs.audioCodec
            && lhs.resolution?.width == rhs.resolution?.width
            && lhs.resolution?.height == rhs.resolution?.height
            && lhs.duration == rhs.duration
            && lhs.bitrate == rhs.bitrate
            && lhs.frameRate == rhs.frameRate
            && lhs.totalFrames == rhs.totalFrames
            && lhs.audioChannels == rhs.audioChannels
            && lhs.audioSampleRate == rhs.audioSampleRate
            && lhs.containerFormat == rhs.containerFormat
    }
}
