import VideoToolbox
import AVFoundation
import Photos
import Speech
import SwiftUI

struct CameraMemory {
    let store:UserDefaults
    func saveZoom(_ value:Double,_ lens:String) { store.set(value,forKey:"zoom."+lens) }
    func saveBias(_ value:Double,_ lens:String) { store.set(value,forKey:"bias."+lens) }
    func zoom(_ lens:String,_ lower:Double,_ upper:Double) -> Double {
        let saved = store.object(forKey:"zoom."+lens) as? Double ?? 1
        return max(lower,min(saved,6,upper))
    }
    func bias(_ lens:String,_ lower:Double,_ upper:Double) -> Double {
        max(lower,-2,min(upper,2,store.double(forKey:"bias."+lens)))
    }
    func saveMic(_ uid:String) { store.set(uid,forKey:"preferredMicUID") }
    func input(_ available:[String],recording:Bool) -> String? {
        guard !recording, let id = store.string(forKey:"preferredMicUID"), available.contains(id) else { return nil }
        return id
    }
}

final class Camera: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label:"prompt.capture")
    @Published var ready = false
    @Published var message = ""
    @Published var heard = ""
    @Published var speechOK = false
    @Published var busy = false
    @Published var failed = false
    private let video = AVCaptureVideoDataOutput()
    private let sound = AVCaptureAudioDataOutput()
    private var writer: AVAssetWriter?
    private var picture: AVAssetWriterInput!
    private var audio: AVAssetWriterInput!
    private var started = false
    private var recognizer = SFSpeechRecognizer(locale: Locale(identifier:"zh-CN"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var active = true

    func report(_ text:String) {
        DispatchQueue.main.async { self.message = text; self.busy = false }
    }
    func prepare() async {
        guard await AVCaptureDevice.requestAccess(for:.video),
              await AVCaptureDevice.requestAccess(for:.audio) else {
            report("请在设置中允许相机和麦克风访问"); return
        }
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning:$0) }
        }
        let ok = permission == .authorized && recognizer?.supportsOnDeviceRecognition == true
        await MainActor.run { self.speechOK = ok }
        guard !Task.isCancelled else { return }
        queue.async { [self] in
            guard active else { return }
            audioSetup()
            guard let mic = AVCaptureDevice.default(for:.audio),
                  let input = try? AVCaptureDeviceInput(device:mic), session.canAddInput(input) else {
                report("无法启动相机或麦克风"); return
            }
            session.addInput(input)
            video.automaticallyConfiguresOutputBufferDimensions = false
            video.deliversPreviewSizedOutputBuffers = false
            video.alwaysDiscardsLateVideoFrames = true
            video.setSampleBufferDelegate(self,queue:queue)
            sound.setSampleBufferDelegate(self,queue:queue)
            guard session.canAddOutput(sound) else { report("无法配置音频"); return }
            session.addOutput(sound)
            let stored = UserDefaults.standard.data(forKey:"camera13").flatMap { try? JSONDecoder().decode(Options.self,from:$0) }
            guard configure(stored ?? Options()) || configure(Options()) else { report("当前镜头无法启动"); return }
            session.startRunning()
            syncInputs()
            DispatchQueue.main.async { self.ready = self.session.isRunning }
        }
    }
    struct Mode: Hashable, Codable {
        var height = 1080
        var fps = 30
        var hdr = false
        var title:String { height == 2160 ? "4K" : "\(height)p" }
    }
    struct Options: Codable, Equatable {
        var mode = Mode()
        var mirror = false
        var steady = true
        var ultra = false
        var selfie = true
    }
    @Published var options = Options()
    @Published var modes = [Mode]()
    @Published var zoom = 1.0
    @Published var exposure = 0.0
    @Published var torchOn = false
    @Published var torchAvailable = false
    @Published var ultraAvailable = false
    @Published var steadyAvailable = false
    @Published var locked = false
    @Published var microphones = [String:String]()
    @Published var selectedMic = ""
    private var device:AVCaptureDevice?
    private var applied = Options()
    private let memory = CameraMemory(store:.standard)
    private var focusID = UUID()

    func audioSetup() {
        let a = AVAudioSession.sharedInstance()
        do {
            try a.setCategory(.playAndRecord,mode:.videoRecording,options:[.defaultToSpeaker,.allowBluetoothHFP])
            try a.setActive(true)
            session.automaticallyConfiguresApplicationAudioSession = false
        } catch { session.automaticallyConfiguresApplicationAudioSession = true }
    }
    func refreshInputs() {
        queue.async { self.syncInputs() }
    }
    private func syncInputs() {
        guard active, session.isRunning else { return }
        let audio = AVAudioSession.sharedInstance()
        let ports = audio.availableInputs ?? []
        if writer == nil {
            let saved = memory.input(ports.map(\.uid),recording:false)
            if audio.preferredInput?.uid != saved {
                let preferred = ports.first { $0.uid == saved }
                // nil lets iOS choose a working route without erasing the user's choice.
                try? audio.setPreferredInput(preferred)
            }
        }
        let inputs = Dictionary(ports.map { ($0.uid,$0.portName) },uniquingKeysWith:{ first,_ in first })
        let selected = audio.currentRoute.inputs.first?.uid ?? ""
        DispatchQueue.main.async { self.microphones = inputs; self.selectedMic = selected }
    }
    func selectMic(_ id:String) {
        queue.async { [self] in
            let a = AVAudioSession.sharedInstance()
            guard active, writer == nil, let input = a.availableInputs?.first(where:{$0.uid == id}) else { return }
            do {
                try a.setPreferredInput(input)
                memory.saveMic(id)
            } catch { report("无法切换麦克风") }
            syncInputs()
        }
    }
    private func formats(_ d:AVCaptureDevice) -> [Mode:AVCaptureDevice.Format] {
        var result = [Mode:AVCaptureDevice.Format]()
        for f in d.formats {
            let dims = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            guard [720,1080,2160].contains(Int(dims.height)),dims.width*9 == dims.height*16 else { continue }
            let pixel = CMFormatDescriptionGetMediaSubType(f.formatDescription)
            let hdr = pixel == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            guard hdr ? f.supportedColorSpaces.contains(.HLG_BT2020) :
                (pixel == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || pixel == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) else { continue }
            for rate in [24,25,30,60] where f.videoSupportedFrameRateRanges.contains(where:{$0.minFrameRate <= Double(rate) && $0.maxFrameRate >= Double(rate)}) {
                let key = Mode(height:Int(dims.height),fps:rate,hdr:hdr)
                if result[key] == nil { result[key] = f }
            }
        }
        return result
    }
    private func configure(_ requested:Options) -> Bool {
        var opt = requested
        guard let d = AVCaptureDevice.default(opt.ultra ? .builtInUltraWideCamera : .builtInWideAngleCamera,
            for:.video,position:opt.selfie ? .front : .back) else { return false }
        let available = formats(d)
        if available[opt.mode] == nil { opt.mode = Mode() }
        guard let format = available[opt.mode] else { return false }
        let change = device?.uniqueID != d.uniqueID
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard (try? d.lockForConfiguration()) != nil else { return false }
        defer { d.unlockForConfiguration() }
        if change {
            guard let input = try? AVCaptureDeviceInput(device:d) else { return false }
            let old = session.inputs.first { $0.ports.contains { $0.mediaType == .video } }
            if let old { session.removeInput(old) }
            guard session.canAddInput(input) else {
                if let old { session.addInput(old) }
                return false
            }
            session.addInput(input)
        }
        if !session.outputs.contains(where: { $0 === video }) {
            guard session.canAddOutput(video) else { return false }
            session.addOutput(video)
        }
        device = d
        focusID = UUID()
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        d.activeFormat = format
        if opt.mode.hdr { d.activeColorSpace = .HLG_BT2020 }
        else if format.supportedColorSpaces.contains(.sRGB) { d.activeColorSpace = .sRGB }
        let frame = CMTime(value:1,timescale:Int32(opt.mode.fps))
        d.activeVideoMinFrameDuration = frame
        d.activeVideoMaxFrameDuration = frame
        let factor = memory.zoom(d.uniqueID,d.minAvailableVideoZoomFactor,d.maxAvailableVideoZoomFactor)
        let bias = Float(memory.bias(d.uniqueID,Double(d.minExposureTargetBias),Double(d.maxExposureTargetBias)))
        d.videoZoomFactor = factor
        if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
        if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
        d.setExposureTargetBias(bias,completionHandler:nil)
        if d.hasTorch && d.isTorchModeSupported(.off) { d.torchMode = .off }
        applied = opt
        // Preserve the device's 8/10-bit native format across lens changes.
        video.videoSettings = [:]
        let c = video.connection(with:.video)
        c?.videoOrientation = .portrait
        if c?.isVideoMirroringSupported == true {
            c?.automaticallyAdjustsVideoMirroring = false
            c?.isVideoMirrored = opt.selfie && opt.mirror
        }
        let stable = c?.isVideoStabilizationSupported == true && format.isVideoStabilizationModeSupported(.standard)
        if c?.isVideoStabilizationSupported == true { c?.preferredVideoStabilizationMode = stable && opt.steady ? .standard : .off }
        let ultra = AVCaptureDevice.default(.builtInUltraWideCamera,for:.video,position:.back) != nil
        let state = opt
        if let data = try? JSONEncoder().encode(state) { UserDefaults.standard.set(data,forKey:"camera13") }
        DispatchQueue.main.async {
            self.options = state
            self.modes = Array(available.keys)
            self.torchAvailable = d.hasTorch
            self.ultraAvailable = ultra
            self.steadyAvailable = stable
            self.zoom = factor * (state.ultra ? 0.5 : 1)
            self.torchOn = false
            self.locked = false
            self.exposure = Double(bias)
            if requested.mode != state.mode { self.message = "该镜头不支持所选格式，已使用 1080p 30 帧" }
        }
        return true
    }
    func update(_ opt:Options) {
        guard ready else { return }
        ready = false
        queue.async { [self] in
            if writer != nil || !configure(opt) { report("无法更改相机设置") }
            DispatchQueue.main.async { self.ready = true }
        }
    }
    func flip() {
        var opt = options
        opt.selfie.toggle()
        opt.ultra = false
        update(opt)
    }
    private func adjust(_ action:@escaping(AVCaptureDevice)->Void) {
        queue.async { [self] in
            guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            action(d)
        }
    }
    func setZoom(_ value:Double) {
        adjust { [self] d in
            let base = applied.ultra ? 0.5 : 1.0
            let factor = min(6,d.maxAvailableVideoZoomFactor,max(d.minAvailableVideoZoomFactor,value/base))
            d.videoZoomFactor = factor
            memory.saveZoom(factor,d.uniqueID)
            DispatchQueue.main.async { self.zoom = factor*base }
        }
    }
    func setBias(_ value:Double) {
        adjust { [self] d in
            let bias = min(d.maxExposureTargetBias,2,max(-2,d.minExposureTargetBias,Float(value)))
            d.setExposureTargetBias(bias,completionHandler:nil)
            memory.saveBias(Double(bias),d.uniqueID)
            DispatchQueue.main.async { self.exposure = Double(bias) }
        }
    }
    func torch() {
        adjust { [self] d in
            let mode:AVCaptureDevice.TorchMode = d.torchMode == .on ? .off : .on
            guard d.isTorchAvailable && d.isTorchModeSupported(mode) else { report("补光灯暂不可用"); return }
            d.torchMode = mode
            DispatchQueue.main.async { self.torchOn = mode == .on }
        }
    }
    func focus(_ point:CGPoint,lock:Bool) {
        adjust { [self] d in
            let id = UUID()
            focusID = id
            if d.isFocusPointOfInterestSupported && d.isFocusModeSupported(.continuousAutoFocus) {
                d.focusPointOfInterest = point
                d.focusMode = .continuousAutoFocus
            }
            if d.isExposurePointOfInterestSupported && d.isExposureModeSupported(.continuousAutoExposure) {
                d.exposurePointOfInterest = point
                d.exposureMode = .continuousAutoExposure
            }
            DispatchQueue.main.async { self.locked = false }
            guard lock else { return }
            queue.asyncAfter(deadline:.now()+0.65) {
                self.adjust { lens in
                    guard self.focusID == id else { return }
                    if lens.isFocusModeSupported(.locked) { lens.focusMode = .locked }
                    if lens.isExposureModeSupported(.locked) { lens.exposureMode = .locked }
                    DispatchQueue.main.async { self.locked = true }
                }
            }
        }
    }
    func videoSettings() -> [String:Any] {
        let m = applied.mode
        var settings:[String:Any] = [AVVideoWidthKey:m.height,AVVideoHeightKey:m.height*16/9,
            AVVideoCodecKey:m.hdr || m.height == 2160 ? AVVideoCodecType.hevc : AVVideoCodecType.h264]
        var properties:[String:Any] = [AVVideoExpectedSourceFrameRateKey:m.fps]
        if m.hdr {
            properties[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel
            settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey:AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey:AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey:AVVideoYCbCrMatrix_ITU_R_2020]
        }
        settings[AVVideoCompressionPropertiesKey] = properties
        return settings
    }
    private var reviewing = false
    func pauseForReview() async throws {
        try await withCheckedThrowingContinuation { (continuation:CheckedContinuation<Void,Error>) in
            queue.async { [self] in
                guard active, writer == nil else {
                    continuation.resume(throwing:CancellationError())
                    return
                }
                reviewing = true
                endSpeech()
                session.stopRunning()
                do {
                    let audio = AVAudioSession.sharedInstance()
                    try audio.setCategory(.playback,mode:.moviePlayback)
                    try audio.setActive(true)
                    continuation.resume()
                } catch { continuation.resume(throwing:error) }
            }
        }
    }
    func resumeAfterReview() {
        ready = false
        queue.async { [self] in
            guard active else { return }
            if reviewing {
                reviewing = false
                audioSetup()
                session.startRunning()
                syncInputs()
            }
            let ok = session.isRunning
            DispatchQueue.main.async {
                self.ready = ok
                if !ok { self.message = "相机未恢复，请返回文稿后重新进入预览" }
            }
        }
    }
    func close() { queue.async { [self] in active = false; endSpeech(); session.stopRunning(); try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation) } }

    func rehearse(_ listen:Bool) {
        heard = ""
        queue.async { [self] in
            endSpeech()
            if listen { listenNow() }
        }
    }
    func start(listen:Bool) {
        failed = false
        heard = ""

        queue.async { [self] in
            let url = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent(UUID().uuidString+".mov")
            do {
                let w = try AVAssetWriter(outputURL:url,fileType:.mov)
                let settings = videoSettings()
                guard w.canApply(outputSettings:settings,forMediaType:.video) else { throw CocoaError(.fileWriteUnknown) }
                picture = AVAssetWriterInput(mediaType:.video,outputSettings:settings)
                audio = AVAssetWriterInput(mediaType:.audio,outputSettings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:44100,AVNumberOfChannelsKey:1,AVEncoderBitRateKey:128000])
                for track in [picture!,audio!] {
                    track.expectsMediaDataInRealTime = true
                    w.add(track)
                }
                guard w.startWriting() else { throw w.error ?? CocoaError(.fileWriteUnknown) }
                writer = w
                started = false
                if listen { listenNow() }
            } catch { fail(error.localizedDescription) }
        }
    }
    private func listenNow() {
        guard recognizer?.isAvailable == true else {
            DispatchQueue.main.async { self.speechOK = false }
            return
        }
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        request = r
        recognition = recognizer?.recognitionTask(with:r) { [weak self, weak r] result,error in
            guard let self, let r else { return }
            self.queue.async {
                guard self.request === r else { return }
                if let text = result?.bestTranscription.formattedString {
                    DispatchQueue.main.async { self.heard = text }
                }
                if error != nil {
                    self.request = nil
                    DispatchQueue.main.async { self.speechOK = false }
                } else if result?.isFinal == true { self.listenNow() }
            }
        }
    }
    private func endSpeech() {
        request = nil
        recognition?.cancel()
        recognition = nil
    }
    private func fail(_ reason:String) {
        endSpeech()
        writer = nil
        DispatchQueue.main.async { self.failed = true; self.message = reason; self.busy = false }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === sound { request?.appendAudioSampleBuffer(sampleBuffer) }
        guard let w = writer else { return }
        if !started {
            guard output === video else { return }
            w.startSession(atSourceTime:CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            started = true
        }
        let track = output === video ? picture! : audio!
        if track.isReadyForMoreMediaData && !track.append(sampleBuffer) || w.status == .failed {
            fail(w.error?.localizedDescription ?? "录制中断")
        }
    }
    func stop() {
        busy = true
        queue.async { [self] in
            endSpeech()
            guard let w = writer, started else { writer?.cancelWriting(); fail("没有录到画面，请重试"); return }
            writer = nil
            refreshInputs()
            picture.markAsFinished()
            audio.markAsFinished()
            w.finishWriting { [self] in
                guard w.status == .completed else { report(w.error?.localizedDescription ?? "录制失败"); return }
                save(w.outputURL)
            }
        }
    }
    func save(_ url:URL) {
        let fallback = "视频已保留在「文件」→「我的 iPhone」→「随读」"
        PHPhotoLibrary.requestAuthorization(for:.addOnly) { [self] status in
            guard status == .authorized || status == .limited else { report(fallback); return }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL:url)
            }) { success,_ in
                if success { try? FileManager.default.removeItem(at:url) }
                self.report(success ? "已保存到相册" : fallback)
            }
        }
    }
}
