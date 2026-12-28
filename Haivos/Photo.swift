import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum Photo {
    static func avatar(_ data: Data) async throws -> UIImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw Failure("无法读取头像。") }
        return UIImage(cgImage: image)
    }

    // Downsample camera originals before decoding, and discard location metadata.
    static func prepare(_ data: Data) async throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw Failure("无法读取图片。") }
        var length = 1920
        for _ in 0..<6 {
            try Task.checkCancellation()
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: length,
            ]
            guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { break }
            let output = NSMutableData()
            guard let encoder = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
            else { break }
            CGImageDestinationAddImage(
                encoder, thumb, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
            guard CGImageDestinationFinalize(encoder) else { break }
            if output.length <= 1_000_000 { return output as Data }
            length = length * 3 / 4
        }
        throw Failure("无法压缩这张图片，请重新选择。")
    }
}

struct SelectedPhoto: View {
    let data: Data
    let index: Int
    let remove: () -> Void
    @State private var image: UIImage?
    @State private var preview = false
    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let image {
                Button {
                    preview = true
                } label: {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 76, height: 76).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }.accessibilityLabel("预览图片 \(index + 1)")
                    .fullScreenCover(isPresented: $preview) {
                        ZStack(alignment: .topTrailing) {
                            Color.black.ignoresSafeArea()
                            Image(uiImage: image).resizable().scaledToFit().frame(
                                maxWidth: .infinity, maxHeight: .infinity)
                            Button("关闭") { preview = false }.foregroundStyle(.white).padding()
                        }
                    }
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(
                        .white, .black.opacity(0.7)
                    )
                    .font(.title3).padding(6)
                }.accessibilityLabel("移除图片 \(index + 1)")
            }
        }.task(id: data) { image = UIImage(data: data) }
    }
}
