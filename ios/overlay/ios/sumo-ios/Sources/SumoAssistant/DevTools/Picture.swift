// Copyright 2026 Amplified Architect

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pictures of a page, as files.
enum Picture {
  private static let mostPixels: CGFloat = 16_384

  static func encode(_ image: CGImage, format: String, quality: Double) -> Data? {
    let data = NSMutableData()
    let type = format == "jpeg" ? UTType.jpeg : UTType.png
    guard let file = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    return CGImageDestinationFinalize(file) ? data as Data : nil
  }

  /// The picture with its longer side at most `longest` pixels.
  static func shrink(_ image: CGImage, to longest: CGFloat) -> CGImage {
    let scale = longest / CGFloat(max(image.width, image.height))
    let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
    guard scale < 1,
      let context = CGContext(
        data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
    else { return image }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(origin: .zero, size: size))
    return context.makeImage() ?? image
  }

  /// Draws a page's PDF sheet, or `area` of it, measured from its upper left corner.
  static func draw(pdf: Data, area: CGRect?, scale: CGFloat) -> CGImage? {
    guard let sheet = CGDataProvider(data: pdf as CFData).flatMap({ CGPDFDocument($0) })?.page(at: 1) else { return nil }
    let box = sheet.getBoxRect(.mediaBox)
    let area = area ?? CGRect(origin: .zero, size: box.size)
    let scale = min(scale, mostPixels / max(area.width, area.height))
    guard
      let context = CGContext(
        data: nil, width: Int(area.width * scale), height: Int(area.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
    else { return nil }
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
    context.scaleBy(x: scale, y: scale)
    context.translateBy(x: -box.minX - area.minX, y: -box.minY - (box.height - area.maxY))
    context.drawPDFPage(sheet)
    return context.makeImage()
  }
}
