import AVFoundation
import CoreImage
import CoreMotion
import Metal
import Photos
import UIKit

class CameraManager: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    @Published var isRecording = false
    @Published var frameCount = 0
    @Published var elapsedTime: TimeInterval = 0
    @Published var isSessionReady = false
    @Published var setupError: String?
    @Published var videoResolution: VideoResolution = .hd1920x1080
    @Published var isBackCamera = true
    @Published var selectedGamma: GammaCurve = .sLog3
    @Published var whiteBalanceKelvin: Float = 5600
    @Published var exposureBias: Float = 0
    @Published var showZebras = false
    @Published var showFalseColor = false
    @Published var zebraThreshold: Float = 0.95
    @Published var selectedCodec: VideoCodec = .hevc420
    @Published var horizonAngle: Double = 0
    @Published var availableStorage: Int64 = 0
    @Published var lastError: String?
    @Published var is10BitSource = false

    @Published var shutterAngle: Double = 180
    @Published var iso: Float = 100
    @Published var isManualExposure = false
    @Published var showFocusPeaking = false
    @Published var frameGuideAspect: FrameGuide = .off
    @Published var audioMode: AudioMode = .mono
    @Published var latestPreviewBuffer: CVPixelBuffer?
    @Published var cinematicVideoEnabled = false
    @Published var apertureValue: Float = 0
    @Published var virtualFStop: Float = 2.8

    enum AudioMode: String, CaseIterable {
        case off = "Off"
        case mono = "Mono"
        case stereo = "Stereo"

        var channelCount: Int {
            switch self {
            case .off: return 0
            case .mono: return 1
            case .stereo: return 2
            }
        }

        var next: AudioMode {
            switch self {
            case .off: return .mono
            case .mono: return .stereo
            case .stereo: return .off
            }
        }
    }

    let shutterAnglePresets: [Double] = [45, 90, 180, 270, 360]

    enum FrameGuide: String, CaseIterable {
        case off = "Off"
        case r169 = "16:9"
        case r169_vert = "9:16"
        case r11 = "1:1"
        case r43 = "4:3"
        case r185 = "1.85:1"
        case r235 = "2.35:1"
        case r239 = "2.39:1"
    }

    enum VideoResolution: String, CaseIterable {
        case hd1920x1080 = "1080p"
        case hd3840x2160 = "4K"

        var size: CGSize {
            switch self {
            case .hd1920x1080: return CGSize(width: 1920, height: 1080)
            case .hd3840x2160: return CGSize(width: 3840, height: 2160)
            }
        }
    }

    enum GammaCurve: String, CaseIterable {
        case sLog3 = "S-Log3"
        case appleLog = "Apple Log"
        case logC3 = "LogC3"
        case vLog = "V-Log"
        case rec709 = "Rec.709"
        case hlg = "HLG"
    }

    enum VideoCodec: String, CaseIterable {
        case hevc420 = "HEVC 4:2:0"
        case hevc10 = "HEVC 10-bit"
        case hevc444 = "HEVC 4:4:4"
        case prores = "ProRes"
    }

    let session = AVCaptureSession()
    private var videoDataOutput: AVCaptureVideoDataOutput!
    private var deviceInput: AVCaptureDeviceInput!
    private var audioDeviceInput: AVCaptureDeviceInput?
    private var audioDataOutput: AVCaptureAudioDataOutput?
    fileprivate var device: AVCaptureDevice!
    private var videoEncoder: VideoEncoder?
    private var targetFPS = 24
    private var targetResolution: VideoResolution = .hd1920x1080

    private var gammaKernels: [GammaCurve: CIColorKernel] = [:]
    private var zebraKernel: CIColorKernel?
    private var falseColorKernel: CIColorKernel?
    private(set) var lutCubeData: [Float]?
    private var lutDimension: Int = 33
    private var focusPeakKernel: CIKernel?
    private var currentExposureDuration: CMTime = .zero

    private let captureQueue = DispatchQueue(label: "com.opencode.capture", qos: .userInitiated)
    private var isProcessing = false
    private var firstFrame = true
    private var captureFrameCount = 0
    private var recordingStartTime: Date?
    private var elapsedTimer: Timer?

    private let ciContext: CIContext
    private let motionManager = CMMotionManager()
    private var setupErrorValue: String?

    override init() {
        let rec709 = CGColorSpace(name: CGColorSpace.itur_709)!
        if let device = MTLCreateSystemDefaultDevice() {
            ciContext = CIContext(mtlDevice: device, options: [.workingColorSpace: rec709])
        } else {
            ciContext = CIContext(options: [.workingColorSpace: rec709])
            setupErrorValue = "Metal unavailable, using software renderer"
        }
        super.init()
        observeLifecycle()
        updateStorage()
        captureQueue.async { [weak self] in
            guard let self = self else { return }
            self.setupGammaKernels()
            DispatchQueue.main.async { self.setupMotion() }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func observeLifecycle() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleAppDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification, object: nil
        )
    }

    @objc private func handleAppDidBecomeActive() {
        if isSessionReady {
            captureQueue.async { [weak self] in
                guard let self = self, !self.session.isRunning else { return }
                self.session.startRunning()
            }
        }
    }

    // MARK: - Gamma Curves

    private func setupGammaKernels() {
        let rec709Source = """
        kernel vec4 rec709_gamma(__sample pixel) {
            vec4 result;
            float a = 0.099;
            float cut = 0.018;
            result.r = (pixel.r >= cut) ? 1.099 * pow(pixel.r, 0.45) - a : 4.5 * pixel.r;
            result.g = (pixel.g >= cut) ? 1.099 * pow(pixel.g, 0.45) - a : 4.5 * pixel.g;
            result.b = (pixel.b >= cut) ? 1.099 * pow(pixel.b, 0.45) - a : 4.5 * pixel.b;
            result.a = pixel.a;
            return result;
        }
        """
        gammaKernels[.rec709] = CIColorKernel(source: rec709Source)

        let slog3Source = """
        kernel vec4 slog3_kernel(__sample pixel) {
            vec4 result;
            float3 lin;
            lin.r = (pixel.r <= 0.04045) ? pixel.r / 12.92 : pow((pixel.r + 0.055) / 1.055, 2.4);
            lin.g = (pixel.g <= 0.04045) ? pixel.g / 12.92 : pow((pixel.g + 0.055) / 1.055, 2.4);
            lin.b = (pixel.b <= 0.04045) ? pixel.b / 12.92 : pow((pixel.b + 0.055) / 1.055, 2.4);
            const float a = 261.5, b = 420.0, c = 1023.0;
            const float d = 0.01, e = 0.19, cut = 0.01125;
            const float slope = 6774.248417149, off = 95.0;
            const float ln10 = 2.302585;
            result.r = (lin.r >= cut) ? (b + log((lin.r + d) / e) / ln10 * a) / c : (lin.r * slope + off) / c;
            result.g = (lin.g >= cut) ? (b + log((lin.g + d) / e) / ln10 * a) / c : (lin.g * slope + off) / c;
            result.b = (lin.b >= cut) ? (b + log((lin.b + d) / e) / ln10 * a) / c : (lin.b * slope + off) / c;
            result.a = pixel.a;
            return result;
        }
        """
        gammaKernels[.sLog3] = CIColorKernel(source: slog3Source)

        let appleLogSource = """
        kernel vec4 apple_log_kernel(__sample pixel) {
            vec4 result;
            float3 lin;
            lin.r = (pixel.r <= 0.04045) ? pixel.r / 12.92 : pow((pixel.r + 0.055) / 1.055, 2.4);
            lin.g = (pixel.g <= 0.04045) ? pixel.g / 12.92 : pow((pixel.g + 0.055) / 1.055, 2.4);
            lin.b = (pixel.b <= 0.04045) ? pixel.b / 12.92 : pow((pixel.b + 0.055) / 1.055, 2.4);
            const float a = 0.00117, b = 0.75;
            const float cut = 0.0001;
            const float ln10 = 2.302585;
            result.r = (lin.r >= cut) ? b * log(lin.r * 100.0 + 1.0) / ln10 : lin.r * a + b * log(cut * 100.0 + 1.0) / ln10 - a * cut;
            result.g = (lin.g >= cut) ? b * log(lin.g * 100.0 + 1.0) / ln10 : lin.g * a + b * log(cut * 100.0 + 1.0) / ln10 - a * cut;
            result.b = (lin.b >= cut) ? b * log(lin.b * 100.0 + 1.0) / ln10 : lin.b * a + b * log(cut * 100.0 + 1.0) / ln10 - a * cut;
            result.a = pixel.a;
            return result;
        }
        """
        gammaKernels[.appleLog] = CIColorKernel(source: appleLogSource)

        let logC3Source = """
        kernel vec4 logc3_kernel(__sample pixel) {
            vec4 result;
            float3 lin;
            lin.r = (pixel.r <= 0.04045) ? pixel.r / 12.92 : pow((pixel.r + 0.055) / 1.055, 2.4);
            lin.g = (pixel.g <= 0.04045) ? pixel.g / 12.92 : pow((pixel.g + 0.055) / 1.055, 2.4);
            lin.b = (pixel.b <= 0.04045) ? pixel.b / 12.92 : pow((pixel.b + 0.055) / 1.055, 2.4);
            float cut = 0.010591;
            float a = 5.0, b = 0.125, c = 0.6;
            float d = 0.001, e = 1.0;
            const float ln10 = 2.302585;
            result.r = (lin.r > cut) ? (log(lin.r * d + e) / ln10 / 0.434 + b) / c : (lin.r * a + b) / c;
            result.g = (lin.g > cut) ? (log(lin.g * d + e) / ln10 / 0.434 + b) / c : (lin.g * a + b) / c;
            result.b = (lin.b > cut) ? (log(lin.b * d + e) / ln10 / 0.434 + b) / c : (lin.b * a + b) / c;
            result.a = pixel.a;
            return result;
        }
        """
        gammaKernels[.logC3] = CIColorKernel(source: logC3Source)

        let vlogSource = """
        kernel vec4 vlog_kernel(__sample pixel) {
            vec4 result;
            float3 lin;
            lin.r = (pixel.r <= 0.04045) ? pixel.r / 12.92 : pow((pixel.r + 0.055) / 1.055, 2.4);
            lin.g = (pixel.g <= 0.04045) ? pixel.g / 12.92 : pow((pixel.g + 0.055) / 1.055, 2.4);
            lin.b = (pixel.b <= 0.04045) ? pixel.b / 12.92 : pow((pixel.b + 0.055) / 1.055, 2.4);
            float cut = 0.01;
            float a = 395.0, b = 8.0, c = 1.21, d = 0.5, e = 6.25;
            const float ln10 = 2.302585;
            result.r = (lin.r > cut) ? (log(lin.r * a + 1.0) / log(b) + d) / c : lin.r * e;
            result.g = (lin.g > cut) ? (log(lin.g * a + 1.0) / log(b) + d) / c : lin.g * e;
            result.b = (lin.b > cut) ? (log(lin.b * a + 1.0) / log(b) + d) / c : lin.b * e;
            result.a = pixel.a;
            return result;
        }
        """
        gammaKernels[.vLog] = CIColorKernel(source: vlogSource)

        let hlgSource = """
        kernel vec4 hlg_kernel(__sample pixel) {
            vec4 result;
            float3 lin;
            lin.r = (pixel.r <= 0.04045) ? pixel.r / 12.92 : pow((pixel.r + 0.055) / 1.055, 2.4);
            lin.g = (pixel.g <= 0.04045) ? pixel.g / 12.92 : pow((pixel.g + 0.055) / 1.055, 2.4);
            lin.b = (pixel.b <= 0.04045) ? pixel.b / 12.92 : pow((pixel.b + 0.055) / 1.055, 2.4);
            float a = 0.17883277, b = 1.0 - 4.0 * a, c = 0.5 - a * log(4.0 * a);
            float cut = 0.0833333;
            const float ln10 = 2.302585;
            result.r = (lin.r <= cut) ? lin.r * 0.5 * sqrt(3.0) : 0.5 * (a * log(lin.r * 12.0 - b) + c);
            result.g = (lin.g <= cut) ? lin.g * 0.5 * sqrt(3.0) : 0.5 * (a * log(lin.g * 12.0 - b) + c);
            result.b = (lin.b <= cut) ? lin.b * 0.5 * sqrt(3.0) : 0.5 * (a * log(lin.b * 12.0 - b) + c);
            result.a = pixel.a;
            return result;
        }
        """
        gammaKernels[.hlg] = CIColorKernel(source: hlgSource)

        setupMonitoringKernels()
    }

    private func setupMonitoringKernels() {
        let zebraSource = """
        kernel vec4 zebra_kernel(__sample pixel, float threshold) {
            float luma = dot(pixel.rgb, vec3(0.299, 0.587, 0.114));
            if (luma > threshold) {
                vec2 pos = destCoord();
                float stripe = mod(floor(pos.x / 6.0 + pos.y / 6.0), 2.0);
                return stripe < 1.0 ? vec4(1.0, 0.0, 0.0, 0.5) : pixel;
            }
            return pixel;
        }
        """
        zebraKernel = CIColorKernel(source: zebraSource)

        let falseColorSource = """
        kernel vec4 false_color_kernel(__sample pixel) {
            float luma = dot(pixel.rgb, vec3(0.299, 0.587, 0.114));
            vec3 color;
            if (luma < 0.1) {
                color = mix(vec3(0.0, 0.0, 0.5), vec3(1.0, 0.0, 1.0), luma / 0.1);
            } else if (luma < 0.4) {
                color = mix(vec3(1.0, 0.0, 1.0), vec3(0.0, 1.0, 0.0), (luma - 0.1) / 0.3);
            } else if (luma < 0.7) {
                color = mix(vec3(0.0, 1.0, 0.0), vec3(1.0, 1.0, 0.0), (luma - 0.4) / 0.3);
            } else {
                color = mix(vec3(1.0, 1.0, 0.0), vec3(1.0, 0.0, 0.0), (luma - 0.7) / 0.3);
            }
            return vec4(color, 1.0);
        }
        """
        falseColorKernel = CIColorKernel(source: falseColorSource)

        let focusPeakSource = """
        kernel vec4 focus_peak_kernel(sampler src, float threshold) {
            vec2 c = samplerCoord(src);
            vec2 s = 1.0 / samplerSize(src);
            float center = sample(src, c).r;
            float left   = sample(src, c + vec2(-s.x, 0.0)).r;
            float right  = sample(src, c + vec2( s.x, 0.0)).r;
            float top    = sample(src, c + vec2(0.0, -s.y)).r;
            float bottom = sample(src, c + vec2(0.0,  s.y)).r;
            float edge = 4.0 * center - left - right - top - bottom;
            vec4 orig = sample(src, c);
            if (abs(edge) > threshold) {
                return mix(orig, vec4(0.0, 1.0, 0.0, 0.5), 0.7);
            }
            return orig;
        }
        """
        focusPeakKernel = CIKernel(source: focusPeakSource)
    }

    func applyGamma(to image: CIImage, gamma: GammaCurve) -> CIImage? {
        guard let kernel = gammaKernels[gamma] ?? gammaKernels[.sLog3] else { return image }
        return kernel.apply(extent: image.extent, arguments: [image])
    }

    private func applyMonitoringOverlays(to image: CIImage) -> CIImage {
        var result = image
        if showZebras, let kernel = zebraKernel {
            let args: [Any] = [image, zebraThreshold]
            if let output = kernel.apply(extent: image.extent, arguments: args) { result = output }
        }
        if showFalseColor, let kernel = falseColorKernel {
            let args: [Any] = [image]
            if let output = kernel.apply(extent: image.extent, arguments: args) { result = output }
        }
        if showFocusPeaking, let kernel = focusPeakKernel {
            if let output = kernel.apply(extent: image.extent, roiCallback: { _, rect in rect }, arguments: [image, 0.08]) {
                result = output
            }
        }
        return result
    }

    // MARK: - LUT Support

    func loadLUT(from url: URL) {
        guard let data = try? String(contentsOf: url) else {
            DispatchQueue.main.async { self.lastError = "Could not read LUT file" }
            return
        }
        var cubeData: [Float] = []
        var dimension = 0
        for line in data.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("LUT_3D_SIZE") {
                dimension = Int(trimmed.components(separatedBy: .whitespaces).last ?? "0") ?? 0
            }
            if trimmed.hasPrefix("#") || trimmed.hasPrefix("TITLE") || trimmed.isEmpty { continue }
            if trimmed.contains("LUT_3D_SIZE") || trimmed == "LUT_3D_INPUT_RANGE" { continue }
            let parts = trimmed.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            if parts.count == 3 {
                if let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                    cubeData.append(r); cubeData.append(g); cubeData.append(b)
                }
            }
        }
        guard dimension > 0 && !cubeData.isEmpty else {
            DispatchQueue.main.async { self.lastError = "Invalid or empty LUT file" }
            return
        }
        lutDimension = dimension; lutCubeData = cubeData
    }

    func clearLUT() { lutCubeData = nil }

    // MARK: - Motion / Horizon

    private func setupMotion() {
        guard motionManager.isDeviceMotionAvailable else { return }
        motionManager.deviceMotionUpdateInterval = 0.05
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self = self, let motion = motion else { return }
            let g = motion.gravity
            var angle = atan2(g.x, -g.y)
            switch UIDevice.current.orientation {
            case .landscapeLeft:
                angle = -angle
            default:
                break
            }
            self.horizonAngle = Double(angle)
        }
    }

    // MARK: - Orientation

    private func startOrientationObserving() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(
            self, selector: #selector(orientationChanged),
            name: UIDevice.orientationDidChangeNotification, object: nil
        )
        updateVideoOrientation()
    }

    @objc private func orientationChanged() {
        updateVideoOrientation()
    }

    private func updateVideoOrientation() {
        let deviceOrientation = UIDevice.current.orientation
        captureQueue.async { [weak self] in
            guard let self = self else { return }
            guard let connection = self.videoDataOutput?.connection(with: .video) else { return }
            if #available(iOS 17.0, *) {
                let angle: CGFloat
                switch deviceOrientation {
                case .landscapeRight: angle = 0
                case .portrait: angle = 90
                case .landscapeLeft: angle = 180
                case .portraitUpsideDown: angle = 270
                default: return
                }
                connection.videoRotationAngle = angle
            } else {
                guard connection.isVideoOrientationSupported else { return }
                let legacy: AVCaptureVideoOrientation
                switch deviceOrientation {
                case .landscapeLeft: legacy = .landscapeLeft
                case .landscapeRight: legacy = .landscapeRight
                case .portrait: legacy = .landscapeRight
                case .portraitUpsideDown: legacy = .landscapeLeft
                default: return
                }
                connection.videoOrientation = legacy
            }
        }
    }

    // MARK: - Storage

    private func updateStorage() {
        do {
            let attrs = try FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
            availableStorage = (attrs[.systemFreeSize] as? Int64) ?? 0
        } catch { availableStorage = 0 }
    }

    // MARK: - Session

    func requestPermissionsAndSetup() async {
        let videoGranted = await AVCaptureDevice.requestAccess(for: .video)
        guard videoGranted else {
            await MainActor.run {
                self.setupError = "Camera access denied. Enable in Settings."
                self.isSessionReady = true
            }
            return
        }
        let _ = await AVCaptureDevice.requestAccess(for: .audio)
        captureQueue.async { [weak self] in self?.setupSession() }
    }

    private func setupSession() {
        session.beginConfiguration()
        session.sessionPreset = .high

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            session.commitConfiguration()
            DispatchQueue.main.async { self.setupError = "No back camera found."; self.isSessionReady = true }
            return
        }
        self.device = device

        guard let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            session.commitConfiguration()
            DispatchQueue.main.async { self.setupError = "Could not create camera input."; self.isSessionReady = true }
            return
        }
        session.addInput(input); deviceInput = input

        let videoOutput = AVCaptureVideoDataOutput()
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: captureQueue)
        guard session.canAddOutput(videoOutput) else {
            session.commitConfiguration()
            DispatchQueue.main.async { self.setupError = "Could not add video output."; self.isSessionReady = true }
            return
        }
        session.addOutput(videoOutput)
        videoDataOutput = videoOutput

        let availableFormats = videoOutput.availableVideoPixelFormatTypes
        if availableFormats.contains(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange) {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]
            DispatchQueue.main.async { self.is10BitSource = true }
        } else {
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        }

        if let audioDevice = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: audioDevice),
           session.canAddInput(audioInput) {
            session.addInput(audioInput)
            audioDeviceInput = audioInput

            let audioOutput = AVCaptureAudioDataOutput()
            audioOutput.setSampleBufferDelegate(self, queue: captureQueue)
            if session.canAddOutput(audioOutput) {
                session.addOutput(audioOutput)
                audioDataOutput = audioOutput
            }
        }

        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: .defaultToSpeaker)
        try? AVAudioSession.sharedInstance().setActive(true)

        session.commitConfiguration()
        session.startRunning()
        DispatchQueue.main.async {
            self.isSessionReady = true
            self.startOrientationObserving()
        }
    }

    // MARK: - Video Data Output Delegate

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output is AVCaptureAudioDataOutput {
            guard isRecording, audioMode != .off else { return }
            videoEncoder?.appendAudioSampleBuffer(sampleBuffer)
            return
        }
        guard !isProcessing else { return }
        isProcessing = true
        if isRecording, firstFrame {
            firstFrame = false
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            videoEncoder?.startSession(at: pts)
        }
        processFrame(sampleBuffer)
    }

    private func processFrame(_ sampleBuffer: CMSampleBuffer) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            isProcessing = false; return
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        let targetWidth = targetResolution.size.width
        let targetHeight = targetResolution.size.height

        var ciImage = CIImage(cvPixelBuffer: pixelBuffer)

        let srcW = ciImage.extent.width
        let srcH = ciImage.extent.height
        let targetAspect = targetWidth / targetHeight
        let srcAspect = srcW / srcH
        let cropRect: CGRect
        if srcAspect > targetAspect {
            let cropW = srcH * targetAspect
            cropRect = CGRect(x: (srcW - cropW) * 0.5, y: 0, width: cropW, height: srcH)
        } else {
            let cropH = srcW / targetAspect
            cropRect = CGRect(x: 0, y: (srcH - cropH) * 0.5, width: srcW, height: cropH)
        }
        ciImage = ciImage.cropped(to: cropRect)

        guard let flatLog = applyGamma(to: ciImage, gamma: selectedGamma) else {
            isProcessing = false; return
        }

        let cs = CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
        let pixelFormat = selectedCodec.pixelFormatType
        let attrs: [String: Any] = [
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as NSDictionary,
        ]

        // --- RECORD PATH: flat log only, no LUT/overlays ---
        if isRecording {
            let scaleX = targetWidth / flatLog.extent.width
            let scaleY = targetHeight / flatLog.extent.height
            let scaled = flatLog.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

            var pbOut: CVPixelBuffer?
            let status = CVPixelBufferCreate(kCFAllocatorDefault, Int(targetWidth), Int(targetHeight),
                                              pixelFormat, attrs as CFDictionary, &pbOut)
            if status == kCVReturnSuccess, let pb = pbOut {
                ciContext.render(scaled, to: pb, bounds: scaled.extent, colorSpace: cs)
                videoEncoder?.appendFrame(pixelBuffer: pb, presentationTime: pts)
            }

            captureFrameCount += 1
            DispatchQueue.main.async { self.frameCount = self.captureFrameCount }
        }

        // --- PREVIEW PATH: LUT + monitoring overlays ---
        var graded = flatLog
        if let lutData = lutCubeData, let lutImage = applyLUT(to: graded, data: lutData, dimension: lutDimension) {
            graded = lutImage
        }
        graded = applyMonitoringOverlays(to: graded)

        let previewW = graded.extent.width
        let previewH = graded.extent.height
        let scaleX = targetWidth / previewW
        let scaleY = targetHeight / previewH
        let finalPreview = graded.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))

        var pbOut: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, Int(targetWidth), Int(targetHeight),
                                          pixelFormat, attrs as CFDictionary, &pbOut)
        if status == kCVReturnSuccess, let pb = pbOut {
            ciContext.render(finalPreview, to: pb, bounds: finalPreview.extent, colorSpace: cs)
            DispatchQueue.main.async { self.latestPreviewBuffer = pb }
        }

        isProcessing = false
    }

    // MARK: - Focus & Exposure

    func focusAtPoint(_ point: CGPoint) {
        captureQueue.async { [weak self] in
            guard let self = self, let device = self.device else { return }
            try? device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = point; device.focusMode = .autoFocus }
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = point; device.exposureMode = .autoExpose }
            device.unlockForConfiguration()
        }
    }

    func lockFocus() {
        captureQueue.async { [weak self] in
            guard let self = self, let device = self.device else { return }
            try? device.lockForConfiguration()
            if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
            device.unlockForConfiguration()
        }
    }

    func unlockFocus() {
        captureQueue.async { [weak self] in
            guard let self = self, let device = self.device else { return }
            try? device.lockForConfiguration()
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            device.unlockForConfiguration()
        }
    }

    func setWhiteBalanceKelvin(_ kelvin: Float) {
        DispatchQueue.main.async { self.whiteBalanceKelvin = kelvin }
        captureQueue.async { [weak self] in
            guard let self = self, let device = self.device else { return }
            let tempTint = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: kelvin, tint: 0)
            let gains = device.deviceWhiteBalanceGains(for: tempTint)
            try? device.lockForConfiguration()
            device.setWhiteBalanceModeLocked(with: gains)
            device.unlockForConfiguration()
        }
    }

    func lockExposure() {
        captureQueue.async { [weak self] in
            guard let self = self, let device = self.device else { return }
            try? device.lockForConfiguration()
            if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
            device.unlockForConfiguration()
        }
        DispatchQueue.main.async { self.isManualExposure = false }
    }

    func unlockExposure() {
        captureQueue.async { [weak self] in
            guard let self = self, let device = self.device else { return }
            try? device.lockForConfiguration()
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.unlockForConfiguration()
        }
    }

    func setExposureBias(_ bias: Float) {
        DispatchQueue.main.async { self.exposureBias = bias }
        captureQueue.async { [weak self] in
            guard let self = self, let device = self.device else { return }
            try? device.lockForConfiguration()
            device.setExposureTargetBias(bias)
            device.unlockForConfiguration()
        }
    }

    // MARK: - Manual Exposure (Shutter Angle & ISO)

    var availableISO: ClosedRange<Float> {
        guard let device = device else { return 24...2000 }
        let minISO = device.activeFormat.minISO
        let maxISO = device.activeFormat.maxISO
        return device.isExposureModeSupported(.custom) ? minISO...maxISO : minISO...maxISO
    }

    func setShutterAngle(_ angle: Double) {
        shutterAngle = angle
        isManualExposure = true
        applyExposure()
    }

    func setISO(_ value: Float) {
        iso = value
        isManualExposure = true
        applyExposure()
    }

    func enableAutoExposure() {
        isManualExposure = false
        captureQueue.async { [weak self] in
            guard let self = self, let device = self.device else { return }
            try? device.lockForConfiguration()
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
        }
    }

    private func applyExposure() {
        guard let device = device, isManualExposure else { return }
        let durationSec = shutterAngle / (360.0 * Double(targetFPS))
        let targetDuration = CMTime(seconds: durationSec, preferredTimescale: 480000)
        let clampedDuration = min(max(targetDuration, device.activeFormat.minExposureDuration), device.activeFormat.maxExposureDuration)
        let clampedISO = min(max(iso, device.activeFormat.minISO), device.activeFormat.maxISO)

        captureQueue.async { [weak self] in
            guard let self = self else { return }
            try? device.lockForConfiguration()
            device.setExposureModeCustom(duration: clampedDuration, iso: clampedISO) { _ in }
            device.unlockForConfiguration()
            DispatchQueue.main.async {
                self.currentExposureDuration = clampedDuration
            }
        }
    }

    // MARK: - Recording

    func startRecording(fps: Int) {
        targetFPS = fps
        captureFrameCount = 0
        frameCount = 0
        elapsedTime = 0
        isProcessing = false
        firstFrame = true
        recordingStartTime = Date()
        updateStorage()
        guard availableStorage > 104_857_600 else {
            DispatchQueue.main.async { self.lastError = "Not enough free space (need at least 100MB)" }
            return
        }

        captureQueue.async { [weak self] in
            guard let self = self else { return }
            self.lockDevice()

            let encoder: VideoEncoder
            do {
                encoder = try VideoEncoder(
                    resolution: self.targetResolution.size,
                    codecType: self.selectedCodec.codecType,
                    pixelFormatType: self.selectedCodec.pixelFormatType,
                    useMain10: self.selectedCodec == .hevc10,
                    audioChannelCount: self.audioMode.channelCount
                )
            } catch {
                DispatchQueue.main.async { self.lastError = error.localizedDescription }
                return
            }
            self.videoEncoder = encoder
            encoder.startWriting()

            DispatchQueue.main.async { self.isRecording = true }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                    guard let self = self, let start = self.recordingStartTime else { return }
                    self.elapsedTime = Date().timeIntervalSince(start)
                }
            }
        }
    }

    func stopRecording(completion: @escaping (Result<Void, Error>) -> Void) {
        captureQueue.async { [weak self] in
            guard let self = self else { return }

            DispatchQueue.main.async {
                self.isRecording = false
                self.elapsedTimer?.invalidate(); self.elapsedTimer = nil
            }

            guard let encoder = self.videoEncoder else {
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "OpenLog", code: -1, userInfo: [NSLocalizedDescriptionKey: "No active recording"])))
                }
                return
            }

            encoder.finishWriting { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success(let url): self.saveToPhotos(url: url, completion: completion)
                case .failure(let error):
                    DispatchQueue.main.async { completion(.failure(error)) }
                }
                self.videoEncoder = nil
            }
        }
    }

    func updateFPSTarget(_ fps: Int) { targetFPS = fps }

    func setResolution(_ resolution: VideoResolution) {
        targetResolution = resolution
        DispatchQueue.main.async { self.videoResolution = resolution }
    }

    // MARK: - Camera Switch

    func switchCamera() {
        let newPosition: AVCaptureDevice.Position = isBackCamera ? .front : .back
        guard let newDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: newPosition),
              let newInput = try? AVCaptureDeviceInput(device: newDevice) else { return }

        captureQueue.async { [weak self] in
            guard let self = self else { return }
            self.session.beginConfiguration()
            self.session.removeInput(self.deviceInput)
            guard self.session.canAddInput(newInput) else {
                self.session.addInput(self.deviceInput)
                self.session.commitConfiguration(); return
            }
            self.session.addInput(newInput)
            self.deviceInput = newInput
            self.device = newDevice
            self.session.commitConfiguration()
            DispatchQueue.main.async { self.isBackCamera = newPosition == .back }
        }
    }

    // MARK: - Internal

    private func lockDevice() {
        guard let device = device else { return }
        try? device.lockForConfiguration()
        if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
        if device.isExposureModeSupported(.locked) { device.exposureMode = .locked }
        if device.isWhiteBalanceModeSupported(.locked) { device.whiteBalanceMode = .locked }
        device.unlockForConfiguration()
    }

    // MARK: - Save to Photos

    private func saveToPhotos(url: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        guard FileManager.default.fileExists(atPath: url.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? Int64, size > 4096 else {
            DispatchQueue.main.async {
                completion(.failure(NSError(domain: "OpenLog", code: -4, userInfo: [NSLocalizedDescriptionKey: "Video file is empty or missing"])))
            }
            return
        }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    let msg = status == .denied ? "Photo library access denied. Enable in Settings > Privacy > Photos." : "Photo library access denied."
                    completion(.failure(NSError(domain: "OpenLog", code: -2, userInfo: [NSLocalizedDescriptionKey: msg])))
                }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            } completionHandler: { success, error in
                DispatchQueue.main.async {
                    if success {
                        try? FileManager.default.removeItem(at: url)
                        completion(.success(()))
                    } else {
                        completion(.failure(error ?? NSError(domain: "OpenLog", code: -3, userInfo: [NSLocalizedDescriptionKey: "Failed to save to Photos"])))
                    }
                }
            }
        }
    }

    // MARK: - LUT

    private func applyLUT(to image: CIImage, data: [Float], dimension: Int) -> CIImage? {
        let size = dimension * dimension * dimension * 4
        var rgbaData = [Float](repeating: 0, count: size)
        for i in 0..<(dimension * dimension * dimension) {
            let idx = i * 3
            rgbaData[i * 4 + 0] = data[idx]
            rgbaData[i * 4 + 1] = data[idx + 1]
            rgbaData[i * 4 + 2] = data[idx + 2]
            rgbaData[i * 4 + 3] = 1.0
        }
        let dataPtr = rgbaData.withUnsafeBufferPointer { Data(buffer: $0) }
        let rec709 = CGColorSpace(name: CGColorSpace.itur_709)!
        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": dimension,
            "inputCubeData": dataPtr,
            kCIInputImageKey: image,
            "inputColorSpace": rec709
        ]) else { return nil }
        return filter.outputImage
    }
}

extension CameraManager.VideoCodec {
    var codecType: AVVideoCodecType {
        switch self {
        case .hevc420: return .hevc
        case .hevc10: return .hevc
        case .hevc444: return .hevc
        case .prores: return .proRes422
        }
    }

    var pixelFormatType: OSType {
        switch self {
        case .hevc10: return kCVPixelFormatType_64RGBAHalf
        default: return kCVPixelFormatType_32BGRA
        }
    }
}

// MARK: - Aperture / Depth Control

extension CameraManager {
    func toggleCinematicMode() {
        cinematicVideoEnabled.toggle()
        apertureValue = virtualFStop
    }

    func setAperture(_ value: Float) {
        virtualFStop = min(max(value, 1.0), 22.0)
        apertureValue = virtualFStop
    }
}

