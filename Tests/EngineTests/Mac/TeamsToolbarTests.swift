import CoreGraphics
import EngineCore
import EngineMac
import Testing

@Suite struct TeamsToolbarTests {
    private func toolbar(_ draw: (CGContext) -> Void) -> RGBAImage {
        let context = CGContext(data: nil, width: 576, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.16, green: 0.16, blue: 0.16, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 576, height: 240))
        draw(context)
        return RGBAImage(context.makeImage()!)!
    }

    @Test func theRedButtonToLeaveIsSeenAndABadgeIsNot() {
        // The handset to leave the call, about 15×6 points
        #expect(showsLeaveButton(toolbar { context in
            context.setFillColor(CGColor(red: 0.83, green: 0.42, blue: 0.43, alpha: 1))
            context.fillEllipse(in: CGRect(x: 480, y: 140, width: 30, height: 12))
        }))
        // The light theme's red button
        #expect(showsLeaveButton(toolbar { context in
            context.setFillColor(CGColor(red: 0.77, green: 0.19, blue: 0.29, alpha: 1))
            context.fill(CGRect(x: 460, y: 130, width: 80, height: 40))
        }))
        // A pop-out chat: purple call buttons and a small red badge on an icon
        #expect(!showsLeaveButton(toolbar { context in
            context.setFillColor(CGColor(red: 0.36, green: 0.37, blue: 0.75, alpha: 1))
            context.fill(CGRect(x: 420, y: 130, width: 120, height: 40))
            context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1))
            context.fillEllipse(in: CGRect(x: 300, y: 160, width: 7, height: 7))
        }))
        #expect(!showsLeaveButton(toolbar { _ in }))
        #expect(leaveButtonArea(windowSize: CGSize(width: 1000, height: 700)) == CGRect(x: 550, y: 0, width: 450, height: 120))
    }
}
