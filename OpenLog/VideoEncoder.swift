import AVFoundation
import VideoToolbox

class VideoEncoder {
    private var assetWriter: AVAssetWriter?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var audioInput: AVAssetWriterInput?
    private var outputURL: URL
    private var isStarted = false
    private var frameCount = 0

    init(resolution: CGSize, codecType: AVVideoCodecType = .hevc, pixelFormatType: OSType = kCVPixelFormatType_32BGRA, useMain10: Bool = false, audioChannelCount: Int = 0) throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory
        let fileName = "67cam_\(Date().timeIntervalSince1970).mov"
        outputURL = dir.appendingPathComponent(fileName)

        assetWriter = try AVAssetWriter(outputURL: outputURL, fileType: .mov)

        let width = Int(resolution.width)
        let height = Int(resolution.height)

        var settings: [String: Any] = [
            AVVideoCodecKey: codecType,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        if useMain10 {
            settings[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true

        let attrs: [String: Any] = [
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormatType,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)

        guard assetWriter?.canAdd(input) == true else {
            throw NSError(domain: "OpenLog", code: -10, userInfo: [NSLocalizedDescriptionKey: "Cannot add video input"])
        }
        assetWriter?.add(input)

        if audioChannelCount > 0 {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: audioChannelCount,
                AVSampleRateKey: 44100,
                AVEncoderBitRateKey: 128_000,
            ]
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aInput.expectsMediaDataInRealTime = true
            guard assetWriter?.canAdd(aInput) == true else {
                throw NSError(domain: "OpenLog", code: -21, userInfo: [NSLocalizedDescriptionKey: "Cannot add audio input"])
            }
            assetWriter?.add(aInput)
            audioInput = aInput
        }
    }

    func startWriting() {
        guard let writer = assetWriter, !isStarted else { return }
        writer.startWriting()
    }

    func startSession(at time: CMTime) {
        guard let writer = assetWriter, !isStarted else { return }
        writer.startSession(atSourceTime: time)
        isStarted = true
    }

    func appendFrame(pixelBuffer: CVPixelBuffer, presentationTime: CMTime) {
        guard let adaptor = adaptor, let writer = assetWriter, isStarted, writer.status == .writing else { return }
        if adaptor.append(pixelBuffer, withPresentationTime: presentationTime) {
            frameCount += 1
        }
    }

    func writtenFrameCount() -> Int { frameCount }

    func appendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard let input = audioInput, input.isReadyForMoreMediaData, let writer = assetWriter, isStarted, writer.status == .writing else { return }
        input.append(sampleBuffer)
    }

    func finishWriting(completion: @escaping (Result<URL, Error>) -> Void) {
        guard let writer = assetWriter else {
            completion(.failure(NSError(domain: "OpenLog", code: -11, userInfo: [NSLocalizedDescriptionKey: "No active writer"])))
            return
        }
        guard writer.status == .writing else {
            completion(.failure(NSError(domain: "OpenLog", code: -12, userInfo: [NSLocalizedDescriptionKey: "Writer not in writing state"])))
            return
        }
        audioInput?.markAsFinished()
        writer.finishWriting { [weak self] in
            guard let self = self else { return }
            switch writer.status {
            case .completed:
                completion(.success(self.outputURL))
            default:
                completion(.failure(writer.error ?? NSError(domain: "OpenLog", code: -13, userInfo: [NSLocalizedDescriptionKey: "Unknown write error"])))
            }
        }
    }
}
