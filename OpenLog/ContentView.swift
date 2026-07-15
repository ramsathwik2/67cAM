import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var cameraManager = CameraManager()
    @State private var selectedFPS: Int = 24
    @State private var showSaveConfirmation = false
    @State private var saveError: String?
    @State private var showGrid = false
    @State private var focusLocked = false
    @State private var exposureLocked = false
    @State private var showLUTPicker = false
    @State private var showGammaPicker = false
    @State private var showCodecPicker = false
    @State private var showResolutionPicker = false
    @State private var showFrameGuidePicker = false
    @State private var activeSlider: SliderType?
    @State private var showTools = false
    private enum SliderType { case iso, wb, aperture }

    private let fpsOptions = [24, 25, 30]

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            ZStack {
                Color.black.ignoresSafeArea()
                CameraPreview(cameraManager: cameraManager, previewBuffer: cameraManager.latestPreviewBuffer)
                    .ignoresSafeArea()
                    .overlay { overlayContent }
                    .onTapGesture { location in
                        if activeSlider != nil {
                            withAnimation { activeSlider = nil }
                            return
                        }
                        let point = CGPoint(
                            x: location.x / geo.size.width,
                            y: location.y / geo.size.height
                        )
                        cameraManager.focusAtPoint(point)
                    }

                VStack(spacing: 0) {
                    statusBar
                    Spacer()
                    if cameraManager.isRecording {
                        recordingBadge
                    }
                    controlBar
                        .padding(.bottom, geo.safeAreaInsets.bottom + 4)
                }
            }
            .overlay(alignment: isLandscape ? .topLeading : .topTrailing) {
                toolsOverlay(isLandscape: isLandscape)
                    .padding(.top, isLandscape ? geo.safeAreaInsets.top + 8 : 50)
                    .padding(isLandscape ? .leading : .trailing, 8)
            }
        }
        .task { await cameraManager.requestPermissionsAndSetup() }
        .onChange(of: selectedFPS) { _, v in cameraManager.updateFPSTarget(v) }
        .onChange(of: cameraManager.exposureBias) { _, v in cameraManager.setExposureBias(v) }
        .onChange(of: cameraManager.whiteBalanceKelvin) { _, v in cameraManager.setWhiteBalanceKelvin(v) }
        .alert("Saved", isPresented: $showSaveConfirmation) {
            Button("OK") {}
        } message: {
            Text("\(cameraManager.frameCount) frames recorded.")
        }
        .alert("Error", isPresented: .init(
            get: { saveError != nil },
            set: { if !$0 { saveError = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(saveError ?? "")
        }
        .alert("Camera Error", isPresented: .init(
            get: { cameraManager.setupError != nil },
            set: { if !$0 { cameraManager.setupError = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(cameraManager.setupError ?? "")
        }
        .alert("Recording Error", isPresented: .init(
            get: { cameraManager.lastError != nil },
            set: { if !$0 { cameraManager.lastError = nil } }
        )) {
            Button("OK") {}
        } message: {
            Text(cameraManager.lastError ?? "")
        }
        .preferredColorScheme(.dark)
        .fileImporter(isPresented: $showLUTPicker, allowedContentTypes: [.cube, .data]) { result in
            if case .success(let url) = result {
                cameraManager.loadLUT(from: url)
            }
        }
    }

    // MARK: - Overlays

    @ViewBuilder
    private var overlayContent: some View {
        ZStack {
            if showGrid { gridOverlay }
            if cameraManager.frameGuideAspect != .off { frameGuideOverlay }
            if showGrid { levelOverlay }
        }
    }

    private var gridOverlay: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { path in
                path.move(to: CGPoint(x: w / 3, y: 0))
                path.addLine(to: CGPoint(x: w / 3, y: h))
                path.move(to: CGPoint(x: 2 * w / 3, y: 0))
                path.addLine(to: CGPoint(x: 2 * w / 3, y: h))
                path.move(to: CGPoint(x: 0, y: h / 3))
                path.addLine(to: CGPoint(x: w, y: h / 3))
                path.move(to: CGPoint(x: 0, y: 2 * h / 3))
                path.addLine(to: CGPoint(x: w, y: 2 * h / 3))
            }
            .stroke(.white.opacity(0.25), lineWidth: 0.5)
        }
    }

    private var levelOverlay: some View {
        GeometryReader { geo in
            let angle = cameraManager.horizonAngle
            let isLevel = abs(angle) < 0.02
            let offset = min(max(CGFloat(angle * 120), -geo.size.width / 2 + 4), geo.size.width / 2 - 4)
            VStack {
                Spacer().frame(height: geo.size.height * 0.35)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.12))
                        .frame(width: geo.size.width - 16, height: 2)
                    Capsule()
                        .fill(isLevel ? Color.green : Color.yellow)
                        .frame(width: 4, height: 14)
                        .offset(x: (geo.size.width - 16) / 2 + offset)
                }
                .frame(width: geo.size.width - 16, height: 16)
                Spacer()
            }
        }
    }

    private var frameGuideOverlay: some View {
        GeometryReader { geo in
            let r = guideRect(geo.size)
            ZStack {
                Color.black.opacity(0.35)
                    .overlay(
                        Rectangle()
                            .fill(.clear)
                            .frame(width: r.width, height: r.height)
                            .blendMode(.destinationOut)
                    )
                    .compositingGroup()
                Rectangle()
                    .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(width: r.width, height: r.height)
            }
        }
        .allowsHitTesting(false)
    }

    private func guideRect(_ size: CGSize) -> CGRect {
        let aspect = cameraManager.frameGuideAspect.aspectRatio
        let viewAspect = size.width / size.height
        if aspect > viewAspect {
            let h = size.width / aspect
            return CGRect(x: 0, y: (size.height - h) / 2, width: size.width, height: h)
        } else {
            let w = size.height * aspect
            return CGRect(x: (size.width - w) / 2, y: 0, width: w, height: size.height)
        }
    }

    // MARK: - Recording Badge

    private var recordingBadge: some View {
        HStack(spacing: 8) {
            Circle().fill(.red).frame(width: 8, height: 8)
            Text(elapsedTimeString)
                .font(.system(size: 15, design: .monospaced))
                .foregroundStyle(.white)
            Text("\(cameraManager.frameCount)f")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Status Bar

    private var statusBar: some View {
        HStack(spacing: 6) {
            Text(cameraManager.videoResolution.rawValue)
                .font(.caption2.monospacedDigit().weight(.semibold))
            Text("\(selectedFPS)")
                .font(.caption2.monospacedDigit().weight(.semibold))
            Text(cameraManager.selectedGamma.rawValue)
                .font(.caption2.weight(.semibold))
            Text(codecLabel)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(codecColor)
            Spacer()
            HStack(spacing: 3) {
                Image(systemName: "externaldrive").font(.caption2)
                Text(storageString).font(.caption2.monospacedDigit())
            }
            .foregroundStyle(.white.opacity(0.5))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial)
    }

    private var codecLabel: String {
        let base = cameraManager.selectedCodec.rawValue
        return cameraManager.is10BitSource ? "\(base) 10b" : base
    }

    private var fStopBlock: some View {
        Button {
            if !cameraManager.cinematicVideoEnabled {
                cameraManager.toggleCinematicMode()
            }
            withAnimation(.easeInOut(duration: 0.15)) {
                activeSlider = activeSlider == .aperture ? nil : .aperture
            }
        } label: {
            VStack(spacing: 0) {
                Text("ƒ/\(cameraManager.cinematicVideoEnabled ? String(format: "%.1f", cameraManager.virtualFStop) : "--")")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                Text(cameraManager.cinematicVideoEnabled ? "IRIS" : "OFF")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .foregroundStyle(cameraManager.cinematicVideoEnabled ? .white : .white.opacity(0.4))
            .frame(width: 50)
            .padding(.vertical, 4)
            .background(activeSlider == .aperture ? Color.cyan.opacity(0.2) : cameraManager.cinematicVideoEnabled ? .white.opacity(0.1) : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var codecColor: Color {
        switch cameraManager.selectedCodec {
        case .prores: return .orange
        case .hevc10: return .yellow
        case .hevc444: return .cyan
        case .hevc420: return .white
        }
    }

    private var audioColor: Color {
        switch cameraManager.audioMode {
        case .off: return .white.opacity(0.5)
        case .mono: return .cyan
        case .stereo: return .cyan
        }
    }

    private var storageString: String {
        let gb = cameraManager.availableStorage / (1024 * 1024 * 1024)
        return "\(gb < 1 ? "<1" : "\(gb)")GB"
    }

    // MARK: - Tools

    @ViewBuilder
    private func toolsOverlay(isLandscape: Bool) -> some View {
        if showTools {
            Group {
                if isLandscape {
                    HStack(spacing: 6) {
                        toolButtons
                        toolsToggle
                    }
                } else {
                    VStack(spacing: 6) {
                        toolButtons
                        toolsToggle
                    }
                }
            }
            .transition(.scale.combined(with: .opacity))
        } else {
            toolsToggle
        }
    }

    private var toolsToggle: some View {
        Button { withAnimation(.easeInOut(duration: 0.15)) { showTools.toggle() } } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.ultraThinMaterial.opacity(0.8))
                .clipShape(Circle())
        }
    }

    @ViewBuilder
    private var toolButtons: some View {
        toolCircle("grid", active: showGrid, color: .yellow) { showGrid.toggle() }
        toolCircle("sun.max", active: cameraManager.showZebras, color: .yellow) { cameraManager.showZebras.toggle() }
        toolCircle("paintpalette", active: cameraManager.showFalseColor, color: .mint) { cameraManager.showFalseColor.toggle() }
        toolCircle("sparkle.magnifyingglass", active: cameraManager.showFocusPeaking, color: .green) { cameraManager.showFocusPeaking.toggle() }
        toolCircle(cameraManager.lutCubeData != nil ? "cube.fill" : "cube", active: cameraManager.lutCubeData != nil, color: .purple) {
            showLUTPicker = true
        }
    }

    private func toolCircle(_ icon: String, active: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(active ? color : .white)
                .frame(width: 28, height: 28)
                .background(.ultraThinMaterial.opacity(0.8))
                .clipShape(Circle())
                .overlay(Circle().stroke(active ? color.opacity(0.6) : .clear, lineWidth: 1.5))
        }
    }

    // MARK: - Control Bar

    private var controlBar: some View {
        VStack(spacing: 4) {
            parameterRow
            if activeSlider != nil {
                sliderRow
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            settingsRow
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .animation(.easeInOut(duration: 0.15), value: activeSlider != nil)
    }

    // MARK: Parameter Row

    private var parameterRow: some View {
        HStack(spacing: 6) {
            shutterAngleBlock
            isoBlock
            whiteBalanceBlock
            fStopBlock
            Spacer()
            cameraButton
            recordButton
        }
    }

    private var shutterAngleBlock: some View {
        Menu {
            ForEach(cameraManager.shutterAnglePresets, id: \.self) { angle in
                Button(action: { cameraManager.setShutterAngle(angle) }) {
                    HStack {
                        Text("\(Int(angle))°")
                        if cameraManager.shutterAngle == angle { Image(systemName: "checkmark") }
                    }
                }
            }
        } label: {
            VStack(spacing: 0) {
                Text("\(Int(cameraManager.shutterAngle))°")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                Text("ANG")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .foregroundStyle(.white)
            .frame(width: 50)
            .padding(.vertical, 4)
            .background(.white.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var isoBlock: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                activeSlider = activeSlider == .iso ? nil : .iso
            }
        } label: {
            VStack(spacing: 0) {
                Text("\(Int(cameraManager.iso))")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                Text("ISO")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .foregroundStyle(.white)
            .frame(width: 50)
            .padding(.vertical, 4)
            .background(activeSlider == .iso ? Color.yellow.opacity(0.2) : .white.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    private var whiteBalanceBlock: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                activeSlider = activeSlider == .wb ? nil : .wb
            }
        } label: {
            VStack(spacing: 0) {
                Text("\(Int(cameraManager.whiteBalanceKelvin))K")
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                Text("WB")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .foregroundStyle(.white)
            .frame(width: 50)
            .padding(.vertical, 4)
            .background(activeSlider == .wb ? Color.orange.opacity(0.2) : .white.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    // MARK: Slider Row

    @ViewBuilder
    private var sliderRow: some View {
        switch activeSlider {
        case .iso:
            VStack(spacing: 2) {
                HStack {
                    Text("Auto").font(.caption2).foregroundStyle(.yellow)
                        .onTapGesture { cameraManager.enableAutoExposure(); activeSlider = nil }
                    Spacer()
                    Text("\(Int(cameraManager.iso))").font(.caption2.monospacedDigit())
                }
                Slider(value: Binding(
                    get: { Double(cameraManager.iso) },
                    set: { cameraManager.setISO(Float($0)) }
                ), in: 50...1600, step: 50)
                .tint(.yellow)
            }
            .padding(.horizontal, 4).padding(.vertical, 2)
        case .wb:
            VStack(spacing: 2) {
                HStack {
                    Spacer()
                    Text("\(Int(cameraManager.whiteBalanceKelvin))K").font(.caption2.monospacedDigit())
                }
                Slider(value: Binding(
                    get: { Double(cameraManager.whiteBalanceKelvin) },
                    set: { cameraManager.setWhiteBalanceKelvin(Float($0)) }
                ), in: 3200...10000, step: 100)
                .tint(.orange)
            }
            .padding(.horizontal, 4).padding(.vertical, 2)
        case .aperture:
            VStack(spacing: 2) {
                HStack {
                    Text(cameraManager.cinematicVideoEnabled ? "On" : "Off").font(.caption2).foregroundStyle(.cyan)
                        .onTapGesture { cameraManager.toggleCinematicMode() }
                    Spacer()
                    Text("ƒ/\(String(format: "%.1f", cameraManager.virtualFStop))").font(.caption2.monospacedDigit())
                }
                Slider(value: Binding(
                    get: { Double(cameraManager.virtualFStop) },
                    set: { cameraManager.setAperture(Float($0)) }
                ), in: 1.0...22.0, step: 0.1)
                .tint(.cyan)
            }
            .padding(.horizontal, 4).padding(.vertical, 2)
        case nil:
            EmptyView()
        }
    }

    private var cameraButton: some View {
        Button(action: { cameraManager.switchCamera() }) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
    }

    // MARK: Settings Row

    private var settingsRow: some View {
        HStack(spacing: 6) {
            pill(cameraManager.videoResolution.rawValue) { showResolutionPicker.toggle() }
            pill("\(selectedFPS)") { cycleFPS() }
            pill(cameraManager.selectedGamma.rawValue) { showGammaPicker.toggle() }
            pill(cameraManager.selectedCodec.rawValue) { showCodecPicker.toggle() }
            Spacer()
            HStack(spacing: 2) {
                Image(systemName: "lock").font(.caption2)
                    .foregroundStyle(exposureLocked ? .yellow : .white.opacity(0.3))
                    .onTapGesture {
                        exposureLocked ? cameraManager.unlockExposure() : cameraManager.lockExposure()
                        exposureLocked.toggle()
                    }
                Image(systemName: focusLocked ? "lock.focus" : "viewfinder").font(.caption2)
                    .foregroundStyle(focusLocked ? .yellow : .white.opacity(0.3))
                    .onTapGesture {
                        focusLocked ? cameraManager.unlockFocus() : cameraManager.lockFocus()
                        focusLocked.toggle()
                    }
            }
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(.white.opacity(0.1)).clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .confirmationDialog("Resolution", isPresented: $showResolutionPicker) {
            ForEach(CameraManager.VideoResolution.allCases, id: \.self) { res in
                Button(res.rawValue) { cameraManager.setResolution(res); cameraManager.videoResolution = res }
            }
        }
        .confirmationDialog("Gamma Curve", isPresented: $showGammaPicker) {
            ForEach(CameraManager.GammaCurve.allCases, id: \.self) { g in
                Button(g.rawValue) { cameraManager.selectedGamma = g }
            }
        }
        .confirmationDialog("Codec", isPresented: $showCodecPicker) {
            ForEach(CameraManager.VideoCodec.allCases, id: \.self) { c in
                Button(c.rawValue) { cameraManager.selectedCodec = c }
            }
        }
        .confirmationDialog("Frame Guide", isPresented: $showFrameGuidePicker) {
            ForEach(CameraManager.FrameGuide.allCases, id: \.self) { fg in
                Button(fg.rawValue) { cameraManager.frameGuideAspect = fg }
            }
        }
    }

    private func pill(_ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 2) {
                Text(text).font(.caption2.monospacedDigit().weight(.semibold))
                Image(systemName: "chevron.down").font(.system(size: 6))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(.white.opacity(0.1)).clipShape(RoundedRectangle(cornerRadius: 5))
        }
    }

    private func cycleFPS() {
        let idx = fpsOptions.firstIndex(of: selectedFPS) ?? 0
        selectedFPS = fpsOptions[(idx + 1) % fpsOptions.count]
        cameraManager.updateFPSTarget(selectedFPS)
    }

    // MARK: Record Button

    private var recordButton: some View {
        Button {
            if cameraManager.isRecording {
                cameraManager.stopRecording { result in
                    switch result {
                    case .success: showSaveConfirmation = true
                    case .failure(let e): saveError = e.localizedDescription
                    }
                }
            } else {
                cameraManager.startRecording(fps: selectedFPS)
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(cameraManager.isRecording ? Color.red : Color.clear)
                    .frame(width: 10, height: 10)
                    .overlay(
                        RoundedRectangle(cornerRadius: 2)
                            .stroke(Color.red, lineWidth: cameraManager.isRecording ? 0 : 2)
                            .frame(width: 10, height: 10)
                    )
                Text(cameraManager.isRecording ? "STOP" : "REC")
                    .font(.caption.weight(.bold).monospaced())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(cameraManager.isRecording ? Color.red.opacity(0.3) : .white.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.red, lineWidth: 1.5))
        }
    }

    // MARK: Helpers

    private var elapsedTimeString: String {
        let t = cameraManager.elapsedTime
        let mins = Int(t) / 60
        let secs = Int(t) % 60
        let tenths = Int((t - Double(Int(t))) * 10)
        return String(format: "%02d:%02d.%d", mins, secs, tenths)
    }
}

extension CameraManager.FrameGuide {
    var aspectRatio: CGFloat {
        switch self {
        case .off: return 16.0 / 9.0
        case .r169: return 16.0 / 9.0
        case .r169_vert: return 9.0 / 16.0
        case .r11: return 1.0
        case .r43: return 4.0 / 3.0
        case .r185: return 1.85
        case .r235: return 2.35
        case .r239: return 2.39
        }
    }
}

extension UTType {
    static let cube = UTType(filenameExtension: "cube") ?? UTType.data
}
