import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

struct NestScanCorrection: View {
    private static let initial = [CGPoint(x: 0.04, y: 0.04), CGPoint(x: 0.96, y: 0.04),
                                  CGPoint(x: 0.96, y: 0.96), CGPoint(x: 0.04, y: 0.96)]
    let source: Data
    let onApply: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rotation = 0
    @State private var contrast = 1.0
    @State private var corners = Self.initial
    @State private var preview: UIImage?
    @State private var failed = false

    @Environment(\.locale) private var locale
    private func tr(_ key: String) -> String { NestCaptureWords.value(key, locale: locale) }

    var body: some View {
        NavigationStack {
            VStack {
                if let preview {
                    GeometryReader { proxy in
                        let scale = min(proxy.size.width / preview.size.width, proxy.size.height / preview.size.height)
                        let size = CGSize(width: preview.size.width * scale, height: preview.size.height * scale)
                        ZStack {
                            Image(uiImage: preview).resizable()
                            Path { path in
                                guard let first = corners.first else { return }
                                path.move(to: screen(first, size))
                                for point in corners.dropFirst() { path.addLine(to: screen(point, size)) }
                                path.closeSubpath()
                            }.stroke(Color.accentColor, lineWidth: 3)
                            ForEach(corners.indices, id: \.self) { index in
                                Circle().fill(Color.accentColor).frame(width: 24, height: 24)
                                    .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                                    .padding(10).contentShape(Rectangle())
                                    .position(screen(corners[index], size))
                                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("ocr-crop")).onChanged { value in
                                        guard size.width > 0, size.height > 0 else { return }
                                        corners[index] = CGPoint(x: max(0, min(1, value.location.x / size.width)),
                                                                 y: max(0, min(1, value.location.y / size.height)))
                                    })
                                    .accessibilityLabel(tr("Crop corner"))
                                    .accessibilityValue((index + 1).formatted())
                                    .accessibilityAdjustableAction { direction in
                                        switch direction {
                                        case .increment:
                                            corners[index].x = min(1, corners[index].x + 0.02)
                                            corners[index].y = min(1, corners[index].y + 0.02)
                                        case .decrement:
                                            corners[index].x = max(0, corners[index].x - 0.02)
                                            corners[index].y = max(0, corners[index].y - 0.02)
                                        @unknown default: break
                                        }
                                    }
                            }
                        }
                        .frame(width: size.width, height: size.height)
                        .coordinateSpace(name: "ocr-crop")
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                    }
                } else { ProgressView() }
                HStack {
                    Button(tr("Rotate"), systemImage: "rotate.right") {
                        rotation = (rotation + 1) % 4
                        corners = Self.initial
                        refreshPreview()
                    }
                    Spacer()
                    Button(tr("Reset")) {
                        rotation = 0; contrast = 1; corners = Self.initial
                        refreshPreview()
                    }
                }
                Slider(value: $contrast, in: 0.7...2.5) { Text(tr("Contrast")) }
                    .onChange(of: contrast) { _, _ in refreshPreview() }
            }
            .padding()
            .navigationTitle(tr("Correct scan"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Recognize text")) {
                        if let corrected = makeImage(crop: true)?.jpegData(compressionQuality: 0.93) {
                            onApply(corrected)
                            dismiss()
                        } else { failed = true }
                    }
                    .disabled(preview == nil)
                }
            }
        }
        .task { refreshPreview(); failed = preview == nil }
        .alert(tr("Scan unavailable"), isPresented: $failed) {
            Button(tr("OK")) {}
        } message: { Text(tr("Check the four crop corners and try again.")) }
    }

    private func screen(_ point: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: point.x * size.width, y: point.y * size.height)
    }

    private func refreshPreview() { preview = makeImage(crop: false) }

    private func makeImage(crop: Bool) -> UIImage? {
        guard var image = CIImage(data: source, options: [.applyOrientationProperty: true]) else { return nil }
        if rotation > 0 { image = image.oriented([.up, .right, .down, .left][rotation]) }
        if crop {
            guard isConvex() else { return nil }
            let rect = image.extent
            func pixel(_ p: CGPoint) -> CGPoint {
                CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + (1 - p.y) * rect.height)
            }
            let filter = CIFilter.perspectiveCorrection()
            filter.inputImage = image
            filter.topLeft = pixel(corners[0])
            filter.topRight = pixel(corners[1])
            filter.bottomRight = pixel(corners[2])
            filter.bottomLeft = pixel(corners[3])
            guard let corrected = filter.outputImage else { return nil }
            image = corrected
        }
        let tones = CIFilter.colorControls()
        tones.inputImage = image
        tones.contrast = Float(contrast)
        guard let output = tones.outputImage, !output.extent.isEmpty,
              let graphic = CIContext(options: [.cacheIntermediates: false]).createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: graphic)
    }

    private func isConvex() -> Bool {
        let turns = (0..<4).map { index -> CGFloat in
            let a = corners[index], b = corners[(index + 1) % 4], c = corners[(index + 2) % 4]
            return (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
        }
        return turns.allSatisfy { $0 > 0.003 }
    }
}
