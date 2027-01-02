import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum Photo {
    static func avatar(_ data: Data) async throws -> UIImage {
        try await thumbnail(data, pixels: 256)
    }

    static func thumbnail(_ data: Data, pixels: Int) async throws -> UIImage {
        try Task.checkCancellation()
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw Failure("无法读取图片。") }
        try Task.checkCancellation()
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

// Session-local and memory only. Keep encoded originals for zoom, never a
// decoded camera-sized bitmap in every cell of a long conversation.
final class PhotoResource {
    let image: UIImage
    let bytes: Data
    init(image: UIImage, bytes: Data) {
        self.image = image
        self.bytes = bytes
    }
}

@MainActor
final class AttachmentCache {
    private let cache = NSCache<NSString, PhotoResource>()

    init() {
        cache.countLimit = 32
        cache.totalCostLimit = 24 * 1024 * 1024
    }

    func resource(for key: NSString) -> PhotoResource? { cache.object(forKey: key) }

    func load(id: String, room: Room, api: Service, pixels: Int) async throws -> PhotoResource {
        let key = AttachmentKey.make(room: room, id: id, pixels: pixels) as NSString
        if let cached = resource(for: key) { return cached }
        let bytes: Data
        if let device = room.channel.device {
            let result = try await api.relay(device, "image", ["conversation_id": room.id, "attachment_id": id])
            bytes = Data(base64Encoded: result.data_base64.string) ?? Data()
        } else {
            bytes = try await api.download(api.request("/haivos/attachments/" + id.escaped + "/content"))
        }
        let image = try await Photo.thumbnail(bytes, pixels: pixels)
        try Task.checkCancellation()
        let photo = PhotoResource(image: image, bytes: bytes)
        insert(photo, key: key)
        return photo
    }

    func insert(_ resource: PhotoResource, key: NSString) {
        guard let bitmap = resource.image.cgImage else { return }
        let cost = bitmap.bytesPerRow * bitmap.height + resource.bytes.count
        if cost <= cache.totalCostLimit / 2 { cache.setObject(resource, forKey: key, cost: cost) }
    }
}

struct SelectedPhoto: View {
    let data: Data
    let index: Int
    let remove: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var image: UIImage?
    @State private var preview = false
    var body: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 14).fill(Color.ink.opacity(0.06))
            if let image {
                Button {
                    preview = true
                } label: {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 76, height: 76).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }.accessibilityLabel("预览图片 \(index + 1)")
                    .modifier(PhotoPresentation(image: image, bytes: data, presented: $preview))
                    .transition(.opacity)
            }
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(
                    .white, .black.opacity(0.7)
                )
                .font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(IconPress()).accessibilityLabel("移除图片 \(index + 1)")
        }.frame(width: 76, height: 76)
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: image != nil)
        .task {
            guard image == nil else { return }
            let thumbnail = try? await Photo.thumbnail(data, pixels: 256)
            if !Task.isCancelled { image = thumbnail ?? UIImage(data: data) }
        }
    }
}

// Each thumbnail owns its own namespace, even when the same attachment is
// shown in both the composer and the transcript.
struct PhotoPresentation: ViewModifier {
    let image: UIImage
    let bytes: Data
    @Binding var presented: Bool
    var siblings: [String] = []
    var start = ""
    var model: ChatModel? = nil
    @Namespace private var zoom
    @Environment(\.accessibilityReduceMotion) private var reduced

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *), !reduced {
            content.matchedTransitionSource(id: "photo", in: zoom)
                .fullScreenCover(isPresented: $presented) {
                    viewer.navigationTransition(.zoom(sourceID: "photo", in: zoom))
                }
        } else {
            content.fullScreenCover(isPresented: $presented) { viewer }
        }
    }

    private var viewer: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let model, siblings.count > 1, let index = siblings.firstIndex(of: start) {
                PhotoPages(ids: siblings, initial: index, model: model, thumbnail: image, bytes: bytes)
            } else {
                FullPhoto(thumbnail: image, bytes: bytes).ignoresSafeArea()
            }
            SheetClose().buttonStyle(WorkspaceHeaderButton()).padding(12)
        }
    }
}

// Scope paging to one message. Only the active page decodes a full-size
// bitmap, and a later page can retry independently of its thumbnail.
private struct PhotoPages: View {
    let ids: [String]
    let initial: Int
    let model: ChatModel
    let thumbnail: UIImage
    let bytes: Data
    @State private var selected: Int?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let index = selected.flatMap { ids.indices.contains($0) ? $0 : nil } ?? initial
        TabView(selection: Binding(get: { index }, set: { selected = $0 })) {
            ForEach(ids.indices, id: \.self) { i in
                Group {
                    if i == initial {
                        FullPhoto(thumbnail: thumbnail, bytes: bytes, active: index == i)
                    } else {
                        PhotoPage(id: ids[i], model: model, active: index == i)
                    }
                }.tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never)).ignoresSafeArea()
        .overlay(alignment: .bottom) {
            HStack(spacing: 6) {
                arrow(-1, index: index)
                Text("\(index + 1) / \(ids.count)").font(.subheadline).monospacedDigit()
                arrow(1, index: index)
            }.foregroundStyle(.white).background(.black.opacity(0.65), in: Capsule())
                .safeAreaPadding(.bottom, 14)
        }
    }

    private func arrow(_ direction: Int, index: Int) -> some View {
        Button {
            withAnimation(reduced ? nil : .easeInOut(duration: 0.22)) { selected = index + direction }
        } label: {
            Image(systemName: direction < 0 ? "chevron.backward" : "chevron.forward")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(IconPress()).disabled(!ids.indices.contains(index + direction))
            .accessibilityLabel(direction < 0 ? "上一张图片" : "下一张图片")
    }
}

private struct PhotoPage: View {
    let id: String
    let model: ChatModel
    let active: Bool
    @Environment(Session.self) private var session
    @State private var resource: PhotoResource?
    @State private var retry = 0
    @State private var failed = false

    var body: some View {
        Group {
            if let resource {
                FullPhoto(thumbnail: resource.image, bytes: resource.bytes, active: active)
            } else if failed {
                Button("重新加载图片") { retry += 1 }.glassButton()
            } else {
                ProgressView().tint(.white)
            }
        }.task(id: "\(id)-\(active)-\(retry)") {
            guard active else { return }
            failed = false
            do {
                let loaded = try await session.attachments.load(id: id, room: model.room, api: model.api, pixels: 432)
                try Task.checkCancellation()
                resource = loaded
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

private struct FullPhoto: View {
    let thumbnail: UIImage
    let bytes: Data
    var active = true
    @State private var original: UIImage?

    var body: some View {
        ZoomPhoto(image: original ?? thumbnail)
            .task(id: active) {
                guard active else { original = nil; return }
                // Limit only the display bitmap. Keep the attachment data unchanged.
                let full = try? await Photo.thumbnail(bytes, pixels: 4096)
                if !Task.isCancelled { original = full }
            }
    }
}

private struct ZoomPhoto: UIViewRepresentable {
    let image: UIImage
    func makeUIView(context: Context) -> PhotoScroll {
        let scroll = PhotoScroll()
        scroll.photo.image = image
        scroll.photo.contentMode = .scaleAspectFit
        scroll.addSubview(scroll.photo)
        scroll.delegate = scroll
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        let tap = UITapGestureRecognizer(target: scroll, action: #selector(PhotoScroll.toggleZoom(_:)))
        tap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(tap)
        return scroll
    }
    func updateUIView(_ scroll: PhotoScroll, context: Context) {
        if scroll.photo.image !== image { scroll.photo.image = image; scroll.setNeedsLayout() }
    }

    final class PhotoScroll: UIScrollView, UIScrollViewDelegate {
        let photo = UIImageView()
        private var lastSize: CGSize = .zero
        private var imageSize: CGSize = .zero

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0,
                  let size = photo.image?.size, size.width > 0, size.height > 0,
                  lastSize != bounds.size || imageSize != size else { return }
            let focus = PhotoFocus(offset: contentOffset, viewport: lastSize, image: contentSize)
            let previousZoom = zoomScale
            lastSize = bounds.size
            imageSize = size
            setZoomScale(1, animated: false)
            let fit = min(bounds.width / size.width, bounds.height / size.height)
            photo.frame = CGRect(x: 0, y: 0, width: size.width * fit, height: size.height * fit)
            contentSize = photo.bounds.size
            setZoomScale(previousZoom, animated: false)
            scrollViewDidZoom(self)
            setContentOffset(focus.offset(viewport: bounds.size, image: contentSize), animated: false)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let x = max(0, (bounds.width - contentSize.width) / 2)
            let y = max(0, (bounds.height - contentSize.height) / 2)
            contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        }

        @objc func toggleZoom(_ recognizer: UITapGestureRecognizer) {
            let animate = !UIAccessibility.isReduceMotionEnabled
            if zoomScale > 1.01 {
                setZoomScale(1, animated: animate)
            } else {
                let p = recognizer.location(in: photo)
                let width = bounds.width / 2.5
                let height = bounds.height / 2.5
                zoom(to: CGRect(x: p.x - width / 2, y: p.y - height / 2, width: width, height: height),
                     animated: animate)
            }
        }
    }
}
