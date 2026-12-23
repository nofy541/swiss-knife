import SwiftUI
import UIKit

struct WalletPhotoCropView: View {
    let image: UIImage
    let onSave: ([String: Data]) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var center = CGSize.zero
    @GestureState private var drag = CGSize.zero
    @State private var error: String?

    private let canvas = CGSize(width: WalletPhotoProject.pointWidth, height: WalletPhotoProject.pointHeight)

    var body: some View {
        compatibleNavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    GeometryReader { geo in
                        let rect = frame(in: geo.size, drag: drag)
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .contentShape(Rectangle())
                            .gesture(DragGesture()
                                .updating($drag) { value, state, _ in state = value.translation }
                                .onEnded { value in center = moved(by: value.translation, in: geo.size) }
                            )
                            .accessibilityLabel(L("Предпросмотр фотокарты"))
                    }
                    .aspectRatio(canvas.width / canvas.height, contentMode: .fit)
                    .frame(maxWidth: 250)
                    slider(L("Масштаб"), value: $zoom, range: 1...4)
                    slider(L("Горизонтальное положение"), value: $center.width, range: -1...1)
                    slider(L("Вертикальное положение"), value: $center.height, range: -1...1)
                    Button(L("Сбросить кадрирование")) {
                        zoom = 1
                        center = .zero
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .padding()
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle(L("Кадрирование и предпросмотр"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Отмена")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(L("Сохранить"), action: save) }
            }
        }
    }

    private func slider(_ label: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline)
            Slider(value: value, in: range).accessibilityLabel(label)
        }
    }

    private func displayedSize(in viewport: CGSize) -> CGSize {
        let scale = max(viewport.width / image.size.width, viewport.height / image.size.height) * zoom
        return CGSize(width: image.size.width * scale, height: image.size.height * scale)
    }

    private func moved(by delta: CGSize, in viewport: CGSize) -> CGSize {
        let displayed = displayedSize(in: viewport)
        let horizontal = max(0, (displayed.width - viewport.width) / 2)
        let vertical = max(0, (displayed.height - viewport.height) / 2)
        func moved(_ position: CGFloat, _ amount: CGFloat, _ limit: CGFloat) -> CGFloat {
            min(1, max(-1, position + (limit > 0 ? amount / limit : 0)))
        }
        return CGSize(width: moved(center.width, delta.width, horizontal),
                      height: moved(center.height, delta.height, vertical))
    }

    private func frame(in viewport: CGSize, drag: CGSize) -> CGRect {
        let size = displayedSize(in: viewport)
        let offset = moved(by: drag, in: viewport)
        return CGRect(
            x: (viewport.width - size.width) / 2 * (1 - offset.width),
            y: (viewport.height - size.height) / 2 * (1 - offset.height),
            width: size.width, height: size.height
        )
    }

    private func save() {
        let rect = frame(in: canvas, drag: .zero)
        var artwork: [String: Data] = [:]
        for (index, name) in WalletPhotoProject.artworkNames.enumerated() {
            let format = UIGraphicsImageRendererFormat()
            format.scale = CGFloat(index + 1)
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: canvas, format: format)
            artwork[name] = renderer.pngData { context in
                context.cgContext.setFillColor(UIColor.black.cgColor)
                context.cgContext.fill(CGRect(origin: .zero, size: canvas))
                image.draw(in: rect)
            }
        }
        if onSave(artwork) { dismiss() }
        else { error = L("Не удалось сохранить оформление. Попробуйте ещё раз.") }
    }
}
