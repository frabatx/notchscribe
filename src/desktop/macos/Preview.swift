import AppKit
import ScreenCaptureKit
import CoreImage
import AVFoundation

// Standalone preview before recording. Live sessions supply their own frames.
typealias Callback = @convention(c) (Int32, Int32, UnsafeRawPointer?, Int32) -> Void
private final class FrameOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    let queue = DispatchQueue(label: "preview.frames", qos: .userInitiated)
    let context = CIContext(options: [.cacheIntermediates: false])
    let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
    let token: Int32
    init(_ token: Int32) { self.token = token }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, let pixel = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]])?.first,
              let status = info[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let bytes = context.jpegRepresentation(of: CIImage(cvPixelBuffer: pixel),colorSpace:rgb) else { return }
        DispatchQueue.main.async { [token] in Preview.shared.deliver(bytes,token) }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [token] in Preview.shared.failed(token) }
    }
}

@MainActor final class Preview: NSObject, SCContentSharingPickerObserver {
    static let shared = Preview()
    var callback: Callback?
    var token: Int32 = -1
    var pickerToken: Int32?
    var picked: SCContentFilter?
    private var output: FrameOutput?
    var stream: SCStream?
    private var mic: Meter?
    var micToken: Int32 = -1
    let picker = SCContentSharingPicker.shared

    func send(_ event:Int32,_ id:Int32,_ payload:Data = Data()) {
        payload.withUnsafeBytes { callback?(event,id,$0.baseAddress,Int32($0.count)) }
    }
    func deliver(_ data:Data,_ id:Int32) {
        if id == token && stream != nil { send(1,id,data) }
    }
    func failed(_ id:Int32) {
        guard id == token else { return }
        stop()
        send(2,id)
    }

    func devices() {
        var list = [[String:String]]()
        for (index,screen) in NSScreen.screens.enumerated() {
            guard let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let name = index == 0 ? "Main screen" : screen.localizedName
            list.append(["id":"screen:\(display)","label":"\(name) (\(Int(screen.frame.width))×\(Int(screen.frame.height)))"])
        }
        let current = AVCaptureDevice.default(for: .audio)
        list.append(["id":"mic:","label":current.map { "Mac default (\($0.localizedName))" } ?? "Mac default"])
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone,.external], mediaType:.audio,position:.unspecified)
        for mic in discovery.devices where mic.hasMediaType(.audio) {
            list.append(["id":"mic:" + mic.uniqueID,"label":mic.localizedName])
        }
        if let json = try? JSONSerialization.data(withJSONObject:list) { send(0,0,json) }
    }

    func choose(_ id:Int32, window:Bool) {
        guard pickerToken == nil else { send(4,id); return }
        pickerToken = id
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = [.singleDisplay,.singleWindow,.singleApplication]
        config.excludedBundleIDs = [Bundle.main.bundleIdentifier].compactMap { $0 }
        config.allowsChangingSelectedContent = false
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        picker.present(using: window ? .window : .display)
    }
    func complete(_ filter:SCContentFilter?) {
        guard let id = pickerToken else { return }
        pickerToken = nil
        picker.remove(self)
        guard token == id else { return }
        guard let filter else { send(4,id); return }
        picked = filter
        var label = filter.style == .display ? "Shared screen" : (filter.style == .window ? "Shared window" : "Shared app")
        if #available(macOS 15.2, *), filter.style == .window, let name = filter.includedWindows.first?.owningApplication?.applicationName {
            label = name + " window"
        }
        send(3,id,Data(label.utf8))
    }
    nonisolated func contentSharingPicker(_ picker:SCContentSharingPicker, didCancelFor stream:SCStream?) {
        Task { @MainActor in self.complete(nil) }
    }
    nonisolated func contentSharingPicker(_ picker:SCContentSharingPicker, didUpdateWith filter:SCContentFilter, for stream:SCStream?) {
        Task { @MainActor in self.complete(filter) }
    }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error:Error) {
        Task { @MainActor in self.complete(nil) }
    }
    func stop() {
        token = -1
        if pickerToken != nil {
            pickerToken = nil
            picker.remove(self)
            picker.isActive = false
        }
        if let old = stream { old.stopCapture { _ in } }
        stream = nil
        output = nil
    }
    enum SelectionError: Error { case unavailable }

    static func filter(for source: String) async throws -> SCContentFilter {
        if source == "picked", let chosen = shared.picked { return chosen }
        if source.hasPrefix("self:") {
            let own = try await SCShareableContent.currentProcess
            guard let w = own.windows.first(where: { String($0.windowID) == source.dropFirst(5) })
            else { throw SelectionError.unavailable }
            return SCContentFilter(desktopIndependentWindow: w)
        }
        guard source.hasPrefix("screen:"), CGPreflightScreenCaptureAccess() else { throw SelectionError.unavailable }
        let list = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = list.displays.first(where: { "screen:\($0.displayID)" == source })
        else { throw SelectionError.unavailable }
        let app = list.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        return SCContentFilter(display: display, excludingApplications: app, exceptingWindows: [])
    }

    func begin(_ source:String, _ id:Int32) {
        stop()
        token = id
        if source == "picker" || source == "chooseDisplay" {
            choose(id,window:source == "picker")
            return
        }
        Task {
            do {
                let filter = try await Self.filter(for: source)
                guard token == id else { return }
                let rect = filter.contentRect
                let scale = min(960/max(1,rect.width),720/max(1,rect.height))
                let config = SCStreamConfiguration()
                config.width = max(2,Int(rect.width*scale)/2*2)
                config.height = max(2,Int(rect.height*scale)/2*2)
                config.showsCursor = false
                config.capturesAudio = false
                config.minimumFrameInterval = CMTime(value:1,timescale:5)
                config.queueDepth = 3
                let output = FrameOutput(id)
                let stream = SCStream(filter:filter,configuration:config,delegate:output)
                try stream.addStreamOutput(output,type:.screen,sampleHandlerQueue:output.queue)
                self.output = output
                self.stream = stream
                try await stream.startCapture()
                if token != id { try? await stream.stopCapture() }
            } catch SelectionError.unavailable {
                if token == id { send(5,id) }
            } catch { failed(id) }
        }
    }

    func stopTest() {
        micToken = -1
        mic?.stop()
        mic = nil
    }
    func test(_ source:String,_ id:Int32) {
        stopTest()
        micToken = id
        Task {
            guard Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") != nil else {
                send(7,id)
                return
            }
            let allowed = await AVCaptureDevice.requestAccess(for:.audio)
            guard micToken == id else { return }
            send(8,id)
            let device = source.isEmpty ? AVCaptureDevice.default(for:.audio) : AVCaptureDevice(uniqueID:source)
            guard allowed, let device, let input = try? AVCaptureDeviceInput(device:device) else { send(7,id); return }
            let meter = Meter()
            mic = meter
            meter.start(input) { level in
                DispatchQueue.main.async {
                    guard self.micToken == id else { return }
                    if level < 0 { self.send(7,id) }
                    else { self.send(6,id,Data([UInt8(level)])) }
                }
            }
        }
    }
}

// Read only AVCapture's level meter, never copy or save microphone samples.
private final class Meter {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label:"preview.level")
    var timer: DispatchSourceTimer?
    func start(_ input:AVCaptureDeviceInput, update:@escaping (Int)->Void) {
        queue.async { [self] in
            let output = AVCaptureAudioDataOutput()
            guard session.canAddInput(input) else { update(-1); return }
            session.addInput(input)
            guard session.canAddOutput(output) else { update(-1); return }
            session.addOutput(output)
            session.startRunning()
            guard session.isRunning, let connection = output.connection(with:.audio) else { update(-1); return }
            let timer = DispatchSource.makeTimerSource(queue:queue)
            timer.schedule(deadline:.now(),repeating:.milliseconds(100))
            timer.setEventHandler {
                let db = connection.audioChannels.map(\.averagePowerLevel).max() ?? -80
                update(Int(max(0,min(100, (db + 55) * 2))))
            }
            self.timer = timer
            timer.resume()
        }
    }
    func stop() {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            session.stopRunning()
        }
    }
}

@_cdecl("studio_media") @MainActor
public func media(_ callback: @convention(c) (Int32, Int32, UnsafeRawPointer?, Int32) -> Void) {
    Preview.shared.callback = callback
}
@_cdecl("studio_request") @MainActor
public func request(_ command:Int32,_ id:Int32,_ value:UnsafePointer<CChar>) {
    let preview = Preview.shared
    switch command {
    case 0: preview.devices()
    case 1: preview.begin(String(cString:value),id)
    case 2: preview.stop()
    case 3: preview.test(String(cString:value),id)
    case 4: preview.stopTest()
    default:
        preview.stop()
        preview.stopTest()
        preview.callback = nil
        preview.picker.remove(preview)
        preview.picker.isActive = false
        preview.picked = nil
    }
}
