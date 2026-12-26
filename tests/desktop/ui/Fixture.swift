import AppKit

// Self-contained test target. Its window is the only source used by --test-preview.
@MainActor private var fixture: NSWindow?
@MainActor private var alternate: NSWindow?
@MainActor private final class Report: NSView {
    var revision = 0
    override var isFlipped: Bool { true }
    override func draw(_ dirty: NSRect) {
        func color(_ n:Int) -> NSColor {
            NSColor(srgbRed:CGFloat(n>>16)/255,green:CGFloat((n>>8)&255)/255,blue:CGFloat(n&255)/255,alpha:1)
        }
        func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ fill:Int,_ r:CGFloat=0) {
            color(fill).setFill()
            NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r).fill()
        }
        func label(_ value:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ ink:Int,_ weight:NSFont.Weight = .medium) {
            (value as NSString).draw(at:NSPoint(x:x,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color(ink)])
        }
        box(0,0,800,490,revision >= 2 ? 0x9CC2D5 : 0xF5F6FA)
        box(0,0,162,490,0x20243C)
        label("Studio North",18,22,18,0xFFFFFF,.bold)
        for (i,key) in ["Overview","Calendar","Weekly sync","Decisions","Resources"].enumerated() {
            let y=CGFloat(77+i*39)
            if i==2 { box(9,y-7,144,31,0x454D7B,6) }
            box(22,y+3,10,10,i==2 ? 0x86CBD5 : 0x7982A8,3)
            label(key,42,y-1,13,i==2 ? 0xFFFFFF : 0xBDC3DB)
        }
        label("Project Alfa   /   Weekly sync",190,24,14,0x65708C)
        label("Release readiness",190,61,31,0x1B2343,.bold)
        label("Product · Design · Engineering",190,108,14,0x656E86)
        box(190,150,580,207,0xFFFFFF,13)
        label("Completed tasks",212,169,17,0x29304A,.semibold)
        label(revision==0 ? "78%" : "86%",680,166,21,0x4556B0,.bold)
        for i in 0..<4 { box(216,CGFloat(225+i*34),519,1,0xE9EBF4) }
        for (i,h) in [32,48,59,46,74,68,88,103,84,108,revision==0 ? 99 : 119].enumerated() {
            box(CGFloat(226+i*47),CGFloat(327-h),29,CGFloat(h),i<6 ? 0xBBC7FA : 0x5466C3,4)
        }
        box(190,375,580,82,0xE1ECEF,10)
        label("Next milestone",213,390,14,0x306A6C,.bold)
        label("Check display scaling and approve the release plan",213,415,17,0x163D42)
    }
}

@_cdecl("studio_fixture") @MainActor
public func report(_ mode:Int32) -> Int32 {
    if mode == 0 {
        fixture?.orderOut(nil); fixture=nil
        alternate?.orderOut(nil); alternate=nil
        return 0
    }
    if mode == 4 {
        let w = NSWindow(contentRect: NSRect(x: 48, y: 120, width: 650, height: 420),
                         styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "Studio North · Agenda"
        w.backgroundColor = .systemIndigo
        w.orderFrontRegardless()
        alternate = w
        return Int32(w.windowNumber)
    }
    if fixture == nil {
        let w=NSWindow(contentRect:NSRect(x:40,y:100,width:800,height:490),styleMask:[.titled],backing:.buffered,defer:false)
        w.title="Studio North · Weekly sync"
        w.contentView=Report(frame:NSRect(x:0,y:0,width:800,height:490))
        w.orderFrontRegardless()
        fixture=w
    }
    if let view=fixture?.contentView as? Report {
        view.revision=Int(mode)-1
        view.needsDisplay=true
        view.displayIfNeeded()
    }
    return Int32(fixture?.windowNumber ?? -1)
}

// Deliver a click to a different window of this same application. Neither an
// activation change nor a global mouse monitor can cover this case.
@_cdecl("studio_test_outside") @MainActor
public func clickOutside() {
    let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                         styleMask: .borderless, backing: .buffered, defer: false)
    let click = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: other.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    NSApp.sendEvent(click)
}

import AVFoundation
import EngineMac
import ScreenCaptureKit

/// Two distinct, deterministic input signals. No speaker playback or microphone access.
package final class TestAudio: MacAudioInput {
    private var timer: DispatchSourceTimer?
    private let speech: [Float]

    // Optional short, synthesized phrase for a run with the on-device recognizer.
    package init(speech url: URL?) throws {
        guard let url else { speech = []; return }
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0, file.length <= 480_000, file.processingFormat.sampleRate == 48_000,
              let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw CocoaError(.fileReadCorruptFile) }
        try file.read(into: pcm)
        speech = Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: Int(pcm.frameLength)))
    }

    package func start(on queue: DispatchQueue, deliver: @escaping (CMSampleBuffer, SCStreamOutputType) -> Void) {
        let clock = CMClockGetHostTimeClock()
        var time = CMClockGetTime(clock)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(20))
        var position = 0
        timer.setEventHandler { [speech] in
            for type in [SCStreamOutputType.microphone, .audio] {
                let rate = type == .microphone ? 16_000 : 48_000
                let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: type == .microphone ? 1 : 2)!
                let n = rate / 50
                let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
                pcm.frameLength = pcm.frameCapacity
                for c in 0..<Int(format.channelCount) {
                    for i in 0..<n {
                        let frequency = type == .microphone ? 500.0 : 900.0
                        if type == .audio && !speech.isEmpty {
                            pcm.floatChannelData![c][i] = position + i < speech.count ? speech[position + i] : 0
                        } else {
                            pcm.floatChannelData![c][i] = Float(0.1 * sin(2 * .pi * frequency * Double(i) / Double(rate)))
                        }
                    }
                }
                if let sample = pcm.sampleBuffer(at: time) { deliver(sample, type) }
            }
            position += 48_000 / 50
            time = CMTimeAdd(time, CMTime(value: 1, timescale: 50))
        }
        self.timer = timer
        timer.resume()
    }
    package func stop() { timer?.cancel(); timer = nil }
}
