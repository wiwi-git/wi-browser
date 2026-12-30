import AppKit
import WebKit
import WiProtocol

@MainActor
enum Screenshot {
    /// 보이는 화면을 CSS 픽셀 크기의 JPEG로 만든다. 그림의 좌표가 곧 `click_at`의 좌표다.
    static func take(_ page: Page, of area: CGRect? = nil) async throws -> (data: Data, size: CGSize) {
        let visible = CGRect(origin: .zero, size: page.viewport)
        let area = (area ?? visible).intersection(visible).integral
        guard area.width >= 1, area.height >= 1 else { throw ToolError("not_visible", "화면에 보이지 않는 요소입니다.") }
        let secrets = try await PageReader.secretRects(page)
        return (try await draw(page.webView, area: area, scale: page.scale, covering: secrets), area.size)
    }

    /// 사용자가 보고 있는 화면. 내 탭에는 AI용 읽기 스크립트가 없으므로 가릴 곳을 따로 찾는다.
    /// `showsReader`면 크게 보는 본문이 페이지를 다 덮어 가릴 것이 없다.
    static func forUser(_ webView: WKWebView, showsReader: Bool) async throws -> Data {
        let scale = webView.pageZoom * webView.magnification
        let area = CGRect(x: 0, y: 0, width: webView.bounds.width / scale, height: webView.bounds.height / scale).integral
        guard area.width >= 1, area.height >= 1 else { throw ToolError("not_visible", "페이지가 보이지 않습니다.") }
        let secrets = showsReader ? [] : try await SecretScript.rects(in: webView)
        return try await draw(webView, area: area, scale: scale, covering: secrets)
    }

    private static func draw(_ webView: WKWebView, area: CGRect, scale: CGFloat, covering secrets: [CGRect]) async throws -> Data {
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
        return data
    }
}
