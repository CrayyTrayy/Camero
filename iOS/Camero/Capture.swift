import AVFoundation
import VideoToolbox
import Foundation

struct Settings: Codable {
    var height = 1080
    var fps = 30
    var lens = "back"
    var bitrate = 10.0
    var focus = -1.0
    var bias = 0.0
    var iso = 0.0
    var shutter = 120.0
    var kelvin = 0.0
    var zoom = 1.0
    var mic = true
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
    private let link: Transport
    private var encoder: VTCompressionSession?
    private var camera: AVCaptureDevice?
    private var config = Settings()
    private var connected = false
    private var micReady = false
    private var warned = false
    private var videoFailureReported = false
    private var generation = 0
    var status: (String) -> Void = { _ in }

    init(link: Transport) {
        self.link = link
        super.init()
        link.onConnected = { [weak self] value in self?.connection(value) }
        link.onControl = { [weak self] data in
            guard let settings = try? JSONDecoder().decode(Settings.self, from: data) else { return }
            self?.change(settings)
        }
    }
    private func connection(_ value: Bool) {
        queue.async {
            self.connected = value
            if !value { self.shutdown() }
        }
    }
    func change(_ next: Settings) {
        queue.async {
            guard self.connected else { return }
            guard [720,1080,2160].contains(next.height), [30,60].contains(next.fps),
                  (2...90).contains(next.bitrate) else { return }
            let old = self.config
            self.config = next
            do {
                if !self.session.isRunning || old.height != next.height || old.fps != next.fps || old.lens != next.lens || old.mic != next.mic {
                    self.shutdown()
                    try self.configure()
                    try self.makeEncoder()
                    self.session.startRunning()
                    guard self.session.isRunning else { throw Failure.output }
                }
                if let enc = self.encoder {
                    let rate = Int(next.bitrate * 1_000_000)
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
        generation += 1
        if session.isRunning { session.stopRunning() }
        if let encoder { VTCompressionSessionInvalidate(encoder) }
        encoder = nil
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
        guard session.canAddOutput(video) else { throw Failure.output }
        session.addOutput(video)
        video.alwaysDiscardsLateVideoFrames = true
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        video.setSampleBufferDelegate(self, queue: queue)
        if let connection = video.connection(with: .video) {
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
                audio.setSampleBufferDelegate(self, queue: queue)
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
        d.videoZoomFactor = min(d.maxAvailableVideoZoomFactor,max(d.minAvailableVideoZoomFactor,CGFloat(s.zoom)))
        if s.focus >= 0 {
            if d.isLockingFocusWithCustomLensPositionSupported {
                d.setFocusModeLocked(lensPosition: Float(min(1,s.focus)),completionHandler:nil)
            } else { notes.append("ручний фокус недоступний") }
        } else if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
        if s.iso > 0 && d.isExposureModeSupported(.custom) {
            let f = d.activeFormat
            let sec = min(f.maxExposureDuration.seconds, max(f.minExposureDuration.seconds,1/max(s.shutter,Double(s.fps))))
            let iso = min(f.maxISO,max(f.minISO,Float(s.iso)))
            d.setExposureModeCustom(duration: CMTime(seconds: sec,preferredTimescale: 1_000_000_000),iso: iso,completionHandler:nil)
            notes.append("ISO "+String(Int(iso)))
        } else if d.isExposureModeSupported(.continuousAutoExposure) {
            d.exposureMode = .continuousAutoExposure
            d.setExposureTargetBias(min(d.maxExposureTargetBias,max(d.minExposureTargetBias,Float(s.bias))),completionHandler:nil)
            if s.iso > 0 { notes.append("ISO лише авто") }
        }
        if s.kelvin > 0 && d.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
            let temp = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: Float(min(9000,max(2000,s.kelvin))),tint: 0)
            var gains = d.deviceWhiteBalanceGains(for: temp)
            func clamp(_ x: Float) -> Float { min(d.maxWhiteBalanceGain,max(1,x)) }
            gains.redGain = clamp(gains.redGain)
            gains.blueGain = clamp(gains.blueGain)
            gains.greenGain = clamp(gains.greenGain)
            d.setWhiteBalanceModeLocked(with: gains,completionHandler:nil)
        } else if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            d.whiteBalanceMode = .continuousAutoWhiteBalance
            if s.kelvin > 0 { notes.append("баланс лише авто") }
        }
        if s.mic && !micReady { notes.append("немає доступу до мікрофона") }
        report((["\(s.height)p · \(s.fps) FPS · H.264",micReady ? "мікрофон увімкнено" : "без звуку"] + notes).joined(separator:" · "))
    }
    private func makeEncoder() throws {
        let spec = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true] as CFDictionary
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
        guard VTSessionSetProperties(enc,propertyDictionary:properties as CFDictionary) == noErr,
              VTCompressionSessionPrepareToEncodeFrames(enc) == noErr else { throw Failure.codec }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard connected, let encoder else { return }
        if output === audio { if config.mic { microphone(sampleBuffer) }; return }
        guard let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let id = generation
        let result = VTCompressionSessionEncodeFrame(encoder,imageBuffer:pixel,presentationTimeStamp:CMSampleBufferGetPresentationTimeStamp(sampleBuffer),duration:CMTime(value:1,timescale:Int32(config.fps)),frameProperties:nil,infoFlagsOut:nil) { [weak self] status,_,sample in
            guard let self else { return }
            self.queue.async {
                guard self.generation == id else { return }
                guard status == noErr, let sample, let bytes = Self.annexB(sample) else {
                    if status != noErr && !self.videoFailureReported {
                        self.videoFailureReported = true
                        self.report("Помилка кодування \(status). Зменште FPS або роздільність.")
                    }
                    return
                }
                self.link.send(bytes)
            }
        }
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
