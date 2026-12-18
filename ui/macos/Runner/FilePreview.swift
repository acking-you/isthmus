import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A small preview of a completed drop. Never enumerate directories or follow
/// references in a movie to another file or URL. Rust still checks the paths
/// again when the user sends.
struct FilePreview: Sendable {
  let folder: Bool
  let bytes: Int?
  let thumbnail: Data?

  static func read(_ path: String) async -> FilePreview? {
    guard path.hasPrefix("/"), !path.utf8.contains(0) else { return nil }
    let url = URL(fileURLWithPath: path, isDirectory: false)
    guard
      let info = try? url.resourceValues(forKeys: [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
        .volumeIsLocalKey, .isUbiquitousItemKey,
      ]), info.isSymbolicLink != true
    else { return nil }
    if info.isDirectory == true { return FilePreview(folder: true, bytes: nil, thumbnail: nil) }
    guard info.isRegularFile == true else { return nil }

    var thumbnail: Data?
    if info.volumeIsLocal == true, info.isUbiquitousItem != true,
      let image = await image(at: url)
    {
      let data = NSMutableData()
      if let output = CGImageDestinationCreateWithData(
        data, UTType.png.identifier as CFString, 1, nil)
      {
        CGImageDestinationAddImage(output, image, nil)
        if CGImageDestinationFinalize(output) { thumbnail = data as Data }
      }
    }
    return FilePreview(folder: false, bytes: info.fileSize, thumbnail: thumbnail)
  }

  private static func image(at url: URL) async -> CGImage? {
    let size = 640
    switch url.pathExtension.lowercased() {
    case "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tiff":
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
      return CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: size,
        ] as CFDictionary)
    case "mp4", "m4v", "mov", "avi", "mkv", "webm":
      let asset = AVURLAsset(
        url: url,
        options: [
          AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: size, height: size)
      return try? await generator.image(at: .zero).image
    default:
      return nil
    }
  }
}
