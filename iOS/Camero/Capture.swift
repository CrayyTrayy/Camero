import AVFoundation
import VideoToolbox
import Foundation
import Vision

struct Settings: Codable {
    var height = 1080
    var fps = 60
    var lens = "back"
    var bitrate = 16.0
    var focus = 0.5
    var autoKeys = ["bitrate","focus","bias","iso","shutter","kelvin"]
    var bias = 0.0
    var iso = 100.0
    var shutter = 120.0
    var kelvin = 5000.0
    var zoom = 1.0
    var mic = true
}

struct CaptureModes {
    static let lenses = ["back","wide","front"]
    static let heights = [720,1080,2160]
    static let rates = [30,60]
    var bits = 0
    static func detect() -> CaptureModes {
        var result = CaptureModes()
        for (l,lens) in lenses.enumerated() {
            let kind: AVCaptureDevice.DeviceType = lens == "wide" ? .builtInUltraWideCamera : .builtInWideAngleCamera
            guard let device = AVCaptureDevice.default(kind,for:.video,position:lens == "front" ? .front : .back) else { continue }
            for format in device.formats {
                let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                guard let h = heights.firstIndex(of:Int(size.height)), Int(size.width) == heights[h]*16/9 else { continue }
                for (r,rate) in rates.enumerated() {
                    if format.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= Double(rate) && $0.maxFrameRate >= Double(rate) }) {
                        result.bits |= 1 << (6*l+2*h+r)
                    }
                }
            }
        }
        return result
    }
    func available(_ lens:String, _ height:Int = 0, _ rate:Int = 0) -> Bool {
        guard let l = Self.lenses.firstIndex(of:lens) else { return false }
        let group = (bits >> (6*l)) & 63
        if height == 0 { return group != 0 }
        guard let h = Self.heights.firstIndex(of:height) else { return false }
        let pair = (group >> (2*h)) & 3
        if rate == 0 { return pair != 0 }
        guard let r = Self.rates.firstIndex(of:rate) else { return false }
        return (pair & (1 << r)) != 0
    }
    func fit(_ input:Settings) -> Settings {
        var s = input
        guard bits != 0 else { return s }
        if !available(s.lens) { s.lens = Self.lenses.first(where:{available($0)}) ?? "back" }
        if !available(s.lens,s.height) {
            s.height = [1080,720,2160].first(where:{available(s.lens,$0)}) ?? 1080
        }
        if !available(s.lens,s.height,s.fps) { s.fps = available(s.lens,s.height,30) ? 30 : 60 }
        return s
    }
}

private enum Failure: String, Error {
    case lens = "Камера недоступна"
    case mode = "Формат недоступний. Спробуйте 1080p30."
    case codec = "Апаратний H.264 недоступний для цього режиму"
    case output = "Не вдалося підключити відеовихід"
}

final class Capture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "camero.capture", qos: .userInitiated)
    private let video = AVCaptureVideoDataOutput()
    private let audio = AVCaptureAudioDataOutput()
    private let audioQueue = DispatchQueue(label:"camero.audio",qos:.userInitiated)
    private let audioLock = NSLock()
    private var audioAllowed = false
    private let link: Transport
    private var encoder: VTCompressionSession?
    private var camera: AVCaptureDevice?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var config = Settings()
    private var connected = false
    private var micReady = false
    private var warned = false
    private var videoFailureReported = false
    private var modes = CaptureModes()
    var foundModes: (CaptureModes)->Void = {_ in}
    var received: (Settings)->Void = {_ in}
    var telemetry: ([String:Double])->Void = {_ in}
    private var lastTick = 0.0, autoRate = 16.0, faceScale = 1.0, faceX = 0.5, faceY = 0.5
    private var autoEV: Float = 0
    private let vision = DispatchQueue(label:"camero.faces",qos:.utility)
    private var detecting = false
    private var generation = 0
    private var inFlight = 0, captures = 0
    private var encoded = 0, encodedFPS = 0.0, encoderEpoch = 0.0
    private var encoderEpochIDR = 0.0
    private var epoch = 0.0, captureFPS = 0.0
    private func safeGains(_ input: AVCaptureDevice.WhiteBalanceGains, _ d: AVCaptureDevice, manual: Bool) -> AVCaptureDevice.WhiteBalanceGains? {
        let limit = d.maxWhiteBalanceGain
        guard limit.isFinite, limit >= 1 else { return nil }
        var result = input
        for key in [\AVCaptureDevice.WhiteBalanceGains.redGain, \.greenGain, \.blueGain] {
            let x = input[keyPath:key]
            guard x.isFinite, manual || (1...limit).contains(x) else { return nil }
            result[keyPath:key] = min(limit,max(1,x))
        }
        return result
    }
    var status: (String) -> Void = { _ in }

    init(link: Transport) {
        self.link = link
        super.init()
        link.onConnected = { [weak self] value in self?.connection(value) }
        link.onControl = { [weak self] data in
            guard let settings = try? JSONDecoder().decode(Settings.self, from: data) else { return }
            self?.change(settings,fromPC:true)
        }
    }
    private func connection(_ value: Bool) {
        queue.async {
            self.connected = value
            if value {
                self.modes = CaptureModes.detect()
                self.foundModes(self.modes)
                self.link.send(Data([12]) + Data(String(self.modes.bits).utf8))
            }
            self.audioLock.withLock { self.audioAllowed = value && self.config.mic }
            if !value { self.shutdown() }
        }
    }
    func change(_ requested: Settings,fromPC: Bool = false) {
        queue.async {
            guard self.connected else { return }
            guard self.modes.bits != 0 else { self.report("Немає сумісних режимів камери");return }
            let next = self.modes.fit(requested)
            if fromPC { self.received(next) }
            if next.lens != requested.lens || next.height != requested.height || next.fps != requested.fps {
                if let json = try? JSONEncoder().encode(next) { self.link.send(Data([7])+json) }
            }
            guard [720,1080,2160].contains(next.height), [30,60].contains(next.fps),
                  (2...90).contains(next.bitrate) else { return }
            let old = self.config
            self.config = next
            self.audioLock.withLock { self.audioAllowed = self.connected && next.mic }
            do {
                if !self.session.isRunning || old.height != next.height || old.fps != next.fps || old.lens != next.lens || old.mic != next.mic {
                    self.shutdown()
                    try self.configure()
                    try self.makeEncoder()
                    self.session.startRunning()
                    guard self.session.isRunning else { throw Failure.output }
                }
                if let enc = self.encoder {
                    if old.height != next.height || old.fps != next.fps { self.autoRate = next.height == 2160 ? 45 : 16 }
                    let rate = Int((next.autoKeys.contains("bitrate") ? self.autoRate : next.bitrate) * 1_000_000)
                    guard VTSessionSetProperty(enc, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: rate)) == noErr else { throw Failure.codec }
                }
                try self.controls()
            } catch {
                self.shutdown()
                self.report((error as? Failure)?.rawValue ?? error.localizedDescription)
            }
        }
    }
    private func report(_ text: String) {
        status(text)
        link.send(Data([6]) + Data(text.utf8))
    }
    private func shutdown() {
        encoded = 0; encodedFPS = 0; encoderEpoch = 0; encoderEpochIDR = 0; captureFPS = 0
        generation += 1; inFlight = 0; epoch = 0; captures = 0
        if session.isRunning { session.stopRunning() }
        if let encoder { VTCompressionSessionInvalidate(encoder) }
        encoder = nil
        rotation = nil
        camera = nil
    }
    private func configure() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.outputs.forEach { session.removeOutput($0) }
        session.inputs.forEach { session.removeInput($0) }
        session.sessionPreset = .inputPriority
        let position: AVCaptureDevice.Position = config.lens == "front" ? .front : .back
        let kind: AVCaptureDevice.DeviceType = config.lens == "wide" ? .builtInUltraWideCamera : .builtInWideAngleCamera
        guard let device = AVCaptureDevice.default(kind, for: .video, position: position) else { throw Failure.lens }
        let target = config.height
        let rate = Double(config.fps)
        let formats = device.formats.filter { format in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return Int(size.height) == target && Int(size.width) == target * 16 / 9 &&
                format.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= rate && $0.maxFrameRate >= rate }
        }
        guard let format = formats.first(where: { CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange }) ?? formats.first else { throw Failure.mode }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw Failure.lens }
        session.addInput(input)
        try device.lockForConfiguration()
        device.activeFormat = format
        let duration = CMTime(value: 1, timescale: Int32(config.fps))
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        device.unlockForConfiguration()
        camera = device
        rotation = AVCaptureDevice.RotationCoordinator(device:device,previewLayer:nil)
        guard session.canAddOutput(video) else { throw Failure.output }
        session.addOutput(video)
        video.alwaysDiscardsLateVideoFrames = true
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        video.setSampleBufferDelegate(self, queue: queue)
        if let connection = video.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
            if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }
        micReady = false
        if config.mic && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let mic = AVCaptureDevice.default(for: .audio), let input = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(input) {
            session.addInput(input)
            if session.canAddOutput(audio) {
                session.addOutput(audio)
                audio.setSampleBufferDelegate(self, queue: audioQueue)
                micReady = true
            }
        }
        warned = false
        videoFailureReported = false
    }
    private func controls() throws {
        guard let d = camera else { return }
        try d.lockForConfiguration()
        defer { d.unlockForConfiguration() }
        let s = config
        var notes: [String] = []
        let a = s.autoKeys
        if a.contains("zoom") { d.videoZoomFactor = d.minAvailableVideoZoomFactor } else { d.videoZoomFactor = min(d.maxAvailableVideoZoomFactor,max(d.minAvailableVideoZoomFactor,CGFloat(s.zoom))) }
        if !a.contains("focus") {
            if d.isLockingFocusWithCustomLensPositionSupported {
                d.setFocusModeLocked(lensPosition: Float(min(1,s.focus)),completionHandler:nil)
            } else { notes.append("ручний фокус недоступний") }
        } else if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
        if (!a.contains("iso") || !a.contains("shutter")) && d.isExposureModeSupported(.custom) {
            let f = d.activeFormat
            let sec = min(f.maxExposureDuration.seconds, max(f.minExposureDuration.seconds,a.contains("shutter") ? min(1/Double(s.fps),d.exposureDuration.seconds) : 1/max(s.shutter,Double(s.fps))))
            let iso = min(f.maxISO,max(f.minISO,a.contains("iso") ? d.iso : Float(s.iso)))
            d.setExposureModeCustom(duration: CMTime(seconds: sec,preferredTimescale: 1_000_000_000),iso: iso,completionHandler:nil)
            if !a.contains("iso") && !a.contains("shutter") { notes.append("EV недоступна при фіксованих ISO і витримці") }
        } else if d.isExposureModeSupported(.continuousAutoExposure) {
            d.exposureMode = .continuousAutoExposure
            d.setExposureTargetBias(min(d.maxExposureTargetBias,max(d.minExposureTargetBias,a.contains("bias") ? autoEV : Float(s.bias))),completionHandler:nil)
            if !a.contains("iso") || !a.contains("shutter") { notes.append("ISO лише авто") }
        }
        if !a.contains("kelvin") && d.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
            let temp = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: Float(min(9000,max(2000,s.kelvin))),tint: 0)
            if let gains = safeGains(d.deviceWhiteBalanceGains(for: temp),d,manual:true) {
                d.setWhiteBalanceModeLocked(with:gains,completionHandler:nil)
            } else { notes.append("Недоступні коефіцієнти балансу білого") }
        } else if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            d.whiteBalanceMode = .continuousAutoWhiteBalance
            if !a.contains("kelvin") { notes.append("баланс лише авто") }
        }
        if s.mic && !micReady { notes.append("немає доступу до мікрофона") }
        report((["\(s.height)p · \(s.fps) FPS · H.264",micReady ? "мікрофон увімкнено" : "без звуку"] + notes).joined(separator:" · "))
    }
    private var ultra60: Bool { config.height == 2160 && config.fps == 60 }
    private func makeEncoder() throws {
        if ultra60 {
            do { try createEncoder(fast: true); return }
            catch {
                if let encoder { VTCompressionSessionInvalidate(encoder) }
                encoder = nil
            }
        }
        try createEncoder(fast: false)
    }
    private func createEncoder(fast: Bool) throws {
        var options: [CFString: Bool] = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true]
        if fast { options[kVTVideoEncoderSpecification_EnableLowLatencyRateControl] = true }
        let spec = options as CFDictionary
        let h = Int32(config.height)
        let result = VTCompressionSessionCreate(allocator:nil,width:h*16/9,height:h,codecType:kCMVideoCodecType_H264,encoderSpecification:spec,imageBufferAttributes:nil,compressedDataAllocator:nil,outputCallback:nil,refcon:nil,compressionSessionOut:&encoder)
        guard result == noErr, let enc = encoder else { throw Failure.codec }
        let properties: [CFString:Any] = [
            kVTCompressionPropertyKey_RealTime:true,
            kVTCompressionPropertyKey_AllowFrameReordering:false,
            kVTCompressionPropertyKey_ProfileLevel:kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_ExpectedFrameRate:config.fps,
            kVTCompressionPropertyKey_MaxKeyFrameInterval:config.fps,
            kVTCompressionPropertyKey_AverageBitRate:Int(config.bitrate*1_000_000)
        ]
        if ultra60 {
            _ = VTSessionSetProperty(enc, key:kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, value:kCFBooleanTrue)
        }
        guard VTSessionSetProperties(enc,propertyDictionary:properties as CFDictionary) == noErr,
              VTCompressionSessionPrepareToEncodeFrames(enc) == noErr else { throw Failure.codec }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audio {
            if audioLock.withLock({ audioAllowed }) { microphone(sampleBuffer) }
            return
        }
        guard connected, let encoder else { return }
        guard let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if epoch == 0 { epoch = now }
        captures += 1
        if now-epoch >= 1 { captureFPS = Double(captures)/(now-epoch); captures = 0; epoch = now }
        if now-lastTick > 0.36 { lastTick = now; adjust(pixel) }
        guard !link.deferVideo, inFlight < (ultra60 ? 6 : 4) else { return }
        inFlight += 1
        let force = ultra60 && now - encoderEpochIDR >= 1
        let frameOptions: CFDictionary? = force ? [kVTEncodeFrameOptionKey_ForceKeyFrame:true] as CFDictionary : nil
        let id = generation
        let result = VTCompressionSessionEncodeFrame(encoder,imageBuffer:pixel,presentationTimeStamp:CMSampleBufferGetPresentationTimeStamp(sampleBuffer),duration:CMTime(value:1,timescale:Int32(config.fps)),frameProperties:frameOptions,infoFlagsOut:nil) { [weak self] status,_,sample in
            guard let self else { return }
            self.queue.async {
                guard self.generation == id else { return }
                self.inFlight = max(0,self.inFlight-1)
                guard status == noErr, let sample, let bytes = Self.annexB(sample) else {
                    if status != noErr && !self.videoFailureReported {
                        self.videoFailureReported = true
                        self.report("Помилка кодування \(status). Зменште FPS або роздільність.")
                    }
                    return
                }
                let stamp = ProcessInfo.processInfo.systemUptime
                if self.encoderEpoch == 0 { self.encoderEpoch = stamp }
                else { self.encoded += 1 }
                if stamp - self.encoderEpoch >= 1 {
                    self.encodedFPS = Double(self.encoded)/(stamp - self.encoderEpoch)
                    self.encoded = 0; self.encoderEpoch = stamp
                }
                self.link.send(bytes)
            }
        }
        if force && result == noErr { encoderEpochIDR = now }
        if result != noErr { inFlight = max(0,inFlight-1) }
        if result != noErr && !warned { warned = true; report("Помилка VideoToolbox: \(result)") }
    }
    private static func annexB(_ sb: CMSampleBuffer) -> Data? {
        guard let block = CMSampleBufferGetDataBuffer(sb), let format = CMSampleBufferGetFormatDescription(sb) else { return nil }
        let size = CMBlockBufferGetDataLength(block)
        guard size > 0, size < 11_990_000 else { return nil }
        var raw = Data(count: size)
        guard raw.withUnsafeMutableBytes({ p in CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:size,destination:p.baseAddress!) }) == noErr else { return nil }
        let start = Data([0,0,0,1])
        var output = Data([2])
        output.reserveCapacity(size+128)
        var offset = 0
        while offset+4 <= size {
            let length = raw[offset..<offset+4].reduce(0) { $0*256 + Int($1) }
            offset += 4
            guard length > 0, offset+length <= size else { return nil }
            if raw[offset] & 31 == 5 && output[0] != 1 {
                var prefix = Data([1])
                for i in 0..<2 {
                    var p: UnsafePointer<UInt8>?
                    var n = 0
                    guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format,parameterSetIndex:i,parameterSetPointerOut:&p,parameterSetSizeOut:&n,parameterSetCountOut:nil,nalUnitHeaderLengthOut:nil) == noErr, let p else { return nil }
                    prefix.append(start);prefix.append(p,count:n)
                }
                prefix.append(output.dropFirst())
                output = prefix
            }
            output.append(start)
            output.append(raw[offset..<offset+length])
            offset += length
        }
        return output
    }
    private func microphone(_ sb: CMSampleBuffer) {
        guard let fmt = CMSampleBufferGetFormatDescription(sb),
              let desc = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee,
              desc.mFormatID == kAudioFormatLinearPCM,
              let block = CMSampleBufferGetDataBuffer(sb) else { return }
        let n = CMSampleBufferGetNumSamples(sb)
        let stride = Int(desc.mBytesPerFrame)
        let floating = desc.mFormatFlags & kAudioFormatFlagIsFloat != 0
        guard n > 0, stride >= (floating ? 4 : 2), desc.mBitsPerChannel == (floating ? 32 : 16),
              CMBlockBufferGetDataLength(block) >= n*stride else { return }
        var raw = Data(count:n*stride)
        guard raw.withUnsafeMutableBytes({ p in CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:n*stride,destination:p.baseAddress!) }) == noErr else { return }
        var packet = Data([3])
        packet.appendBE(UInt32(desc.mSampleRate))
        if !floating && stride == 2 { packet.append(raw) }
        else {
            raw.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
                for i in 0..<n {
                    let value: Int16
                    if floating {
                        let x = p.loadUnaligned(fromByteOffset:i*stride,as:Float.self)
                        value = Int16(max(-1,min(x,1))*32767)
                    } else { value = p.loadUnaligned(fromByteOffset:i*stride,as:Int16.self) }
                    packet.appendBE(value.byteSwapped)
                }
            }
        }
        link.send(packet)
    }
}

extension Capture {
    private func adjust(_ pixel: CVPixelBuffer) {
        guard let d = camera else { return }
        let a = config.autoKeys
        if a.contains("bitrate"), let encoder {
            let top = Double(config.height == 2160 ? 45 : config.height == 1080 ? 15 : 8) * (config.fps == 60 ? 1 : 0.65)
            let nextRate = min(top,max(2,link.congested ? autoRate * 0.78 : autoRate + 0.25))
            if nextRate != autoRate {
                autoRate = nextRate
                VTSessionSetProperty(encoder,key:kVTCompressionPropertyKey_AverageBitRate,value:NSNumber(value:Int(autoRate*1e6)))
            }
        }
        let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? 0
        let turn = angle.isFinite ? ((Int((angle/90).rounded()) % 4)+4)%4 : 0
        if a.contains("zoom") && !detecting {
            detecting = true
            vision.async {
                let request = VNDetectFaceRectanglesRequest()
                try? VNImageRequestHandler(cvPixelBuffer:pixel,orientation:[.up,.right,.down,.left][turn],options:[:]).perform([request])
                let rect = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width })?.boundingBox
                self.queue.async {
                    self.detecting = false
                    guard self.camera === d, self.config.autoKeys.contains("zoom") else { return }
                    let x = Double(rect?.midX ?? 0.5), y = 1-Double(rect?.midY ?? 0.5)
                    let raw = [(x,y),(y,1-x),(1-x,1-y),(1-y,x)][turn]
                    self.faceX = self.faceX*0.65 + raw.0*0.35
                    self.faceY = self.faceY*0.65 + raw.1*0.35
                    self.faceScale = self.faceScale*0.7 + min(2.5,max(1,0.46/Double(rect?.height ?? 0.46)))*0.3
                }
            }
        }
        if a.contains("bias") {
            CVPixelBufferLockBaseAddress(pixel,.readOnly)
            if let p = CVPixelBufferGetBaseAddressOfPlane(pixel,0)?.assumingMemoryBound(to:UInt8.self) {
                let w = CVPixelBufferGetWidthOfPlane(pixel,0), h = CVPixelBufferGetHeightOfPlane(pixel,0), pitch = CVPixelBufferGetBytesPerRowOfPlane(pixel,0)
                var total = 0
                for y in 0..<10 { for x in 0..<10 { total += Int(p[(h*(2*y+1)/20)*pitch + w*(2*x+1)/20]) } }
                autoEV = 0.8*autoEV + 0.2*max(-1,min(1,(112-Float(total)/100)/64))
            }
            CVPixelBufferUnlockBaseAddress(pixel,.readOnly)
        }
        if (try? d.lockForConfiguration()) != nil {
            let ai = a.contains("iso"), at = a.contains("shutter")
            let target = a.contains("bias") ? autoEV : Float(config.bias)
            if ai && at && a.contains("bias") && abs(target-d.exposureTargetBias) > 0.05 {
                d.setExposureTargetBias(min(d.maxExposureTargetBias,max(d.minExposureTargetBias,target)),completionHandler:nil)
            } else if ai != at && d.isExposureModeSupported(.custom) {
                let factor = pow(2.0, min(0.5,max(-0.5,Double(target-d.exposureTargetOffset)*0.55)))
                let f = d.activeFormat
                let t = min(1/Double(config.fps),min(f.maxExposureDuration.seconds,max(f.minExposureDuration.seconds,d.exposureDuration.seconds*(at ? factor : 1))))
                let iso = min(f.maxISO,max(f.minISO,d.iso * (ai ? Float(factor) : 1)))
                d.setExposureModeCustom(duration:CMTime(seconds:t,preferredTimescale:1_000_000_000),iso:iso,completionHandler:nil)
            }
            d.unlockForConfiguration()
        }
        let gains = safeGains(d.deviceWhiteBalanceGains,d,manual:false)
        var values:[String:Double] = ["rotation":Double(turn*90),"capture":captureFPS,"encoded":encodedFPS,"zoom":a.contains("zoom") ? faceScale : Double(d.videoZoomFactor),"focus":Double(d.lensPosition),"bias":Double(d.exposureMode == .custom ? d.exposureTargetOffset : d.exposureTargetBias),"iso":Double(d.iso),"shutter":1/max(0.000001,d.exposureDuration.seconds),"thermal":Double(ProcessInfo.processInfo.thermalState.rawValue),"bitrate":a.contains("bitrate") ? autoRate : config.bitrate,"x":faceX,"y":faceY,"scale":a.contains("zoom") ? faceScale : 1]
        if let gains {
            let t = d.temperatureAndTintValues(for:gains).temperature
            if t.isFinite { values["kelvin"] = Double(t) }
        }
        values = values.filter { $0.value.isFinite }
        telemetry(values)
        if let data = try? JSONEncoder().encode(values) { link.send(Data([8])+data) }
    }
}
