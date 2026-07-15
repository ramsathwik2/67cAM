import MetalKit
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let cameraManager: CameraManager
    let previewBuffer: CVPixelBuffer?

    func makeUIView(context: Context) -> MetalPreviewView {
        MetalPreviewView(frame: .zero, device: MTLCreateSystemDefaultDevice())
    }

    func updateUIView(_ view: MetalPreviewView, context: Context) {
        view.pixelBuffer = previewBuffer
    }
}

final class MetalPreviewView: MTKView {
    private var commandQueue: MTLCommandQueue?
    private var metalContext: CIContext?
    var pixelBuffer: CVPixelBuffer? {
        didSet { setNeedsDisplay() }
    }

    override init(frame frameRect: CGRect, device: MTLDevice?) {
        let dev = device ?? MTLCreateSystemDefaultDevice()
        super.init(frame: frameRect, device: dev)
        commandQueue = dev?.makeCommandQueue()
        if let d = dev { metalContext = CIContext(mtlDevice: d) }
        isPaused = true
        enableSetNeedsDisplay = true
        framebufferOnly = false
        clearColor = MTLClearColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ rect: CGRect) {
        guard let pb = pixelBuffer,
              let drawable = currentDrawable,
              let cmdBuf = commandQueue?.makeCommandBuffer(),
              let ctx = metalContext else { return }
        var image = CIImage(cvPixelBuffer: pb)
        let w = image.extent.width, h = image.extent.height
        // Rotate to match device orientation (camera delivers native landscapeRight)
        // Transforms keep extent origin at (0,0) so aspect-fill centering works
        switch UIDevice.current.orientation {
        case .portrait:
            image = image.transformed(by: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0))
        case .portraitUpsideDown:
            image = image.transformed(by: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w))
        case .landscapeLeft:
            image = image.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h))
        default: break
        }
        let scale = max(drawableSize.width / image.extent.width,
                        drawableSize.height / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let offX = (drawableSize.width - scaled.extent.width) * 0.5
        let offY = (drawableSize.height - scaled.extent.height) * 0.5
        let centered = scaled.transformed(by: CGAffineTransform(translationX: offX, y: offY))
        let cs = CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
        ctx.render(centered, to: drawable.texture, commandBuffer: cmdBuf,
                   bounds: CGRect(origin: .zero, size: drawableSize),
                   colorSpace: cs)
        cmdBuf.present(drawable)
        cmdBuf.commit()
    }
}
