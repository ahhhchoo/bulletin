import SwiftUI
import ImageIO

/// Crop a photo before it is pinned: pick a shape (as shot, square, 4:5 or 3:2), then pinch and drag to frame it.
/// It can't be cropped so tight that the picture gets blurry: the cropped part always keeps at least `minSide` pixels
/// on its shorter side.
struct PhotoCropView: View {
    let image: UIImage
    let onCancel: () -> Void
    let onDone: (UIImage) -> Void

    enum Shape: String, CaseIterable, Identifiable {
        case original = "As shot", square = "Square", portrait = "4:5", landscape = "3:2"
        var id: String { rawValue }
    }

    /// The smallest a crop may be, in pixels, on its shorter side.
    static let minSide: CGFloat = 600

    @State private var shape = Shape.original
    @State private var zoom: CGFloat = 1
    @State private var settledZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var settledOffset: CGSize = .zero
    @State private var room = CGSize(width: 360, height: 480)

    private var pixelSize: CGSize { CGSize(width: image.cgImage?.width ?? 1, height: image.cgImage?.height ?? 1) }

    private func ratio(_ s: Shape) -> CGFloat {
        switch s {
        case .original: pixelSize.width / max(pixelSize.height, 1)
        case .square: 1
        case .portrait: 4 / 5
        case .landscape: 3 / 2
        }
    }

    /// The crop frame on screen: the chosen shape, as big as fits.
    private var frameSize: CGSize {
        let r = ratio(shape)
        let w = min(room.width, room.height * r)
        return CGSize(width: w, height: w / r)
    }
    /// How much the picture is scaled to just cover the frame.
    private var baseScale: CGFloat {
        max(frameSize.width / pixelSize.width, frameSize.height / pixelSize.height)
    }
    /// Zooming stops before the crop gets smaller than `minSide` pixels.
    private var maxZoom: CGFloat {
        let limit = min(frameSize.width, frameSize.height) / Self.minSide / baseScale
        return min(5, max(1, limit))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                // (no title bar: opened from the composer the screen gets no top safe area, so anything up there ends up
                // under the status bar. Everything you need is at the bottom.)
                Color.clear.frame(height: 12)

                GeometryReader { geo in
                    picture
                        .frame(width: geo.size.width, height: geo.size.height)
                        .onAppear { room = CGSize(width: geo.size.width - 32, height: geo.size.height - 32) }
                        .onChange(of: geo.size) { _, s in room = CGSize(width: s.width - 32, height: s.height - 32) }
                }

                Text(maxZoom <= 1.01 ? "This photo is small, so it can't be zoomed in further." : "Pinch to zoom, drag to move.")
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                    .padding(.top, 10)

                HStack(spacing: 8) {
                    ForEach(Shape.allCases) { s in
                        Button {
                            withAnimation(.snappy(duration: 0.3)) {
                                shape = s
                                zoom = 1; settledZoom = 1; offset = .zero; settledOffset = .zero
                            }
                        } label: {
                            Text(s.rawValue)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(shape == s ? .black : .white)
                                .padding(.horizontal, 14).frame(height: 34)
                                .background(shape == s ? Color.white : Color.white.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.top, 16)

                // Cancel and Done sit at the bottom, where a thumb reaches them (at the top they ended up under the
                // status bar and couldn't be tapped)
                HStack(spacing: 12) {
                    Button(action: onCancel) {
                        Text("Cancel")
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(.white.opacity(0.14), in: Capsule())
                    }
                    Button { onDone(cropped()) } label: {
                        Text("Done")
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(.black)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(.white, in: Capsule())
                    }
                }
                .buttonStyle(PressableStyle())
                .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 8)
            }
        }
        .preferredColorScheme(.dark)
        // no keyboard here: close any that was open (the caption's). If one stays up anyway, the buttons stay above it.
        .onAppear { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
    }

    /// The photo inside the crop frame, with a faint rule-of-thirds grid.
    private var picture: some View {
        let f = frameSize, s = baseScale * zoom
        return Image(uiImage: image)
            .resizable()
            .frame(width: pixelSize.width * s, height: pixelSize.height * s)
            .offset(offset)
            .frame(width: f.width, height: f.height)
            .clipped()
            .overlay { grid.allowsHitTesting(false) }
            .overlay(Rectangle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
            .contentShape(.rect)
            .gesture(
                SimultaneousGesture(
                    MagnifyGesture()
                        .onChanged { v in
                            zoom = min(maxZoom, max(1, settledZoom * v.magnification))
                            offset = clamped(offset)
                        }
                        .onEnded { _ in
                            settledZoom = zoom
                            offset = clamped(offset); settledOffset = offset
                        },
                    DragGesture()
                        .onChanged { v in
                            offset = clamped(CGSize(width: settledOffset.width + v.translation.width,
                                                    height: settledOffset.height + v.translation.height))
                        }
                        .onEnded { _ in settledOffset = offset }
                )
            )
            .accessibilityLabel("Photo, cropped to \(shape.rawValue)")
    }

    private var grid: some View {
        GeometryReader { g in
            Path { p in
                for i in 1...2 {
                    let x = g.size.width * CGFloat(i) / 3, y = g.size.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: g.size.height))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y))
                }
            }
            .stroke(.white.opacity(0.25), lineWidth: 0.75)
        }
    }

    /// Keeps the photo covering the whole frame.
    private func clamped(_ o: CGSize) -> CGSize {
        let s = baseScale * zoom
        let maxX = max(0, (pixelSize.width * s - frameSize.width) / 2)
        let maxY = max(0, (pixelSize.height * s - frameSize.height) / 2)
        return CGSize(width: min(maxX, max(-maxX, o.width)), height: min(maxY, max(-maxY, o.height)))
    }

    /// The part of the photo inside the frame, at full resolution.
    private func cropped() -> UIImage {
        guard let cg = image.cgImage else { return image }
        let s = baseScale * zoom, f = frameSize
        let rect = CGRect(x: (pixelSize.width * s / 2 - f.width / 2 - offset.width) / s,
                          y: (pixelSize.height * s / 2 - f.height / 2 - offset.height) / s,
                          width: f.width / s, height: f.height / s).integral
            .intersection(CGRect(origin: .zero, size: pixelSize))
        guard let piece = cg.cropping(to: rect) else { return image }
        return UIImage(cgImage: piece)
    }

    /// A photo the right way up, at most `maxSide` pixels, ready to crop (camera originals are far bigger).
    static func upright(_ data: Data, maxSide: Int = 3000) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxSide]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// True for a GIF that moves (those aren't cropped; they are pinned as they are).
    static func isAnimated(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(source) > 1
    }
}
