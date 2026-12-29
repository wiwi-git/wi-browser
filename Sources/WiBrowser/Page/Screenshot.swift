import AppKit
import WebKit
import WiProtocol

@MainActor
enum Screenshot {
    /// 보이는 화면을 CSS 픽셀 크기의 JPEG로 만든다. 그림의 좌표가 곧 `click_at`의 좌표다.
    static func take(_ tab: Tab, of area: CGRect? = nil) async throws -> (data: Data, size: CGSize) {
        let webView = tab.webView
        let scale = webView.pageZoom * webView.magnification
        let page = CGRect(x: 0, y: 0, width: webView.bounds.width / scale, height: webView.bounds.height / scale)
        let area = (area ?? page).intersection(page).integral
        guard area.width >= 1, area.height >= 1 else { throw ToolError("not_visible", "화면에 보이지 않는 요소입니다.") }
        let secrets = try await PageReader.secretRects(tab)
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(
            x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale)
        let image = try await webView.takeSnapshot(configuration: configuration)
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(area.width), pixelsHigh: Int(area.height), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { throw ToolError("screenshot_failed", "그림을 만들지 못했습니다.") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        NSColor.white.setFill()
        CGRect(origin: .zero, size: area.size).fill()
        image.draw(in: CGRect(origin: .zero, size: area.size))
        NSColor.black.setFill()
        for secret in secrets {
            // 그림은 아래에서 위로 그린다.
            let local = secret.offsetBy(dx: -area.minX, dy: -area.minY)
            CGRect(x: local.minX, y: area.height - local.maxY, width: local.width, height: local.height).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else {
            throw ToolError("screenshot_failed", "그림을 만들지 못했습니다.")
        }
        return (data, area.size)
    }
}
