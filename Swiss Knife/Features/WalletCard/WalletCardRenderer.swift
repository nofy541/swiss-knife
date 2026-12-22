import UIKit

enum WalletCardRenderer {
    static let cardSize = CGSize(width: 1536, height: 969)

    static func normalize(_ image: UIImage, maxDimension: CGFloat = 2560) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let longest = max(size.width, size.height)
        guard longest > maxDimension else { return fixedOrientation(image) }

        let scale = maxDimension / longest
        let target = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        return pngImage(from: image, size: target)
    }

    static func fixedOrientation(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        return pngImage(from: image, size: image.size)
    }

    static func pngImage(from image: UIImage, size: CGSize) -> UIImage {
        guard image.size.width > 0, image.size.height > 0, size.width > 0, size.height > 0 else { return image }
        let scale = max(size.width / image.size.width, size.height / image.size.height)
        let scaled = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = CGPoint(x: (size.width - scaled.width) / 2,
                             y: (size.height - scaled.height) / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: origin, size: scaled))
        }
    }

    static func png(from image: UIImage, size: CGSize) -> Data? {
        pngImage(from: image, size: size).pngData()
    }

    static func cropAndRender(
        _ image: UIImage,
        zoom: CGFloat,
        offset: CGSize,
        viewportSize: CGSize,
        outputSize: CGSize = cardSize
    ) -> Data? {
        let imgSize = image.size
        guard imgSize.width > 0, imgSize.height > 0,
              viewportSize.width > 0, viewportSize.height > 0,
              outputSize.width > 0, outputSize.height > 0 else {
            return png(from: image, size: outputSize)
        }
        let baseScale = max(viewportSize.width / imgSize.width, viewportSize.height / imgSize.height)
        let displayed = CGSize(width: imgSize.width * baseScale * zoom,
                               height: imgSize.height * baseScale * zoom)
        let ratioX = outputSize.width / viewportSize.width
        let ratioY = outputSize.height / viewportSize.height
        let drawSize = CGSize(width: displayed.width * ratioX, height: displayed.height * ratioY)
        let drawOrigin = CGPoint(
            x: ((viewportSize.width - displayed.width) / 2 + offset.width) * ratioX,
            y: ((viewportSize.height - displayed.height) / 2 + offset.height) * ratioY
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: outputSize, format: format).image { _ in
            image.draw(in: CGRect(origin: drawOrigin, size: drawSize))
        }.pngData()
    }

    static func pdf(from image: UIImage, size: CGSize = cardSize) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size), format: format)
        return renderer.pdfData { ctx in
            ctx.beginPage()
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func image(fromArt data: Data) -> UIImage? {
        if let image = UIImage(data: data) { return image }
        guard let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { return nil }
        let rect = page.getBoxRect(.mediaBox)
        guard rect.width > 0, rect.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { ctx in
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: rect.height)
            cg.scaleBy(x: 1, y: -1)
            cg.drawPDFPage(page)
        }
    }

    static func thumbnail(fromImage image: UIImage, maxDimension: CGFloat = 480) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        return png(from: image, size: target)
    }
}
