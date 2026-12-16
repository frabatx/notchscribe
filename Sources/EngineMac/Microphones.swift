import AVFoundation
import EngineCore

func availableMicrophones() -> [Microphone] {
    AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
        .devices.map { Microphone(id: $0.uniqueID, name: $0.localizedName) }
}

/// The microphone a recording really uses: the chosen one if it is connected, otherwise the Mac's default. Always
/// by its ID: a remembered microphone that is not plugged in recorded nothing (9/11, the RODE), and "the default"
/// left unnamed is not sure to switch a recording already going.
func effectiveMicrophoneID(_ chosen: String?) -> String? {
    if let chosen, AVCaptureDevice(uniqueID: chosen) != nil { return chosen }
    return AVCaptureDevice.default(for: .audio)?.uniqueID
}

func microphoneName(_ id: String?) -> String? {
    id.flatMap { AVCaptureDevice(uniqueID: $0)?.localizedName }
}

/// One microphone opened only to measure how loud it is: the sound goes nowhere.
final class MicrophoneTester: NSObject, MicrophoneTest, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    var onLevel: ((Float) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "notchscribe.microphone-test")
    private var loudest: Float = 0
    private var since = 0.0

    init?(microphoneID: String?) {
        let device = microphoneID.flatMap { AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .audio)
        guard let device, let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        let output = AVCaptureAudioDataOutput()
        // Float samples, as the level meter reads them (a USB microphone may send integers)
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsNonInterleaved: true,
        ]
        super.init()
        guard session.canAddInput(input), session.canAddOutput(output) else { return nil }
        session.addInput(input)
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
    }

    func start() {
        queue.async { [session] in session.startRunning() }
    }

    func stop() {
        queue.async { [session] in session.stopRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = sampleBuffer.pcmBuffer else { return }
        loudest = max(loudest, buffer.level)
        let now = CMTimeGetSeconds(sampleBuffer.presentationTimeStamp)
        guard now - since >= 0.1 else { return }
        onLevel?(loudest)
        loudest = 0
        since = now
    }
}
