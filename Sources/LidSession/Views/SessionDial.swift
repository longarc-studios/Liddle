import SwiftUI

struct SessionDial: View {
    let seconds: Int
    let running: Bool
    let recovery: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var time: String { String(format: "%02d:%02d", seconds / 60, seconds % 60) }
    private var fraction: Double { Double(seconds) / 3600 }
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.24))
                .overlay(Circle().strokeBorder(.white.opacity(0.07)))
            Circle()
                .inset(by: 17)
                .fill(
                    LinearGradient(
                        colors: [.white.opacity(0.10), .clear, .black.opacity(0.15)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .overlay(
                    Circle().inset(by: 17).strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.38), .white.opacity(0.02), .white.opacity(0.14)],
                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.7))
            if !opaque && contrast == .standard {
                Prism(trackPointer: !reduceMotion)
                    .frame(width: 166, height: 166)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            if recovery {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(.orange)
            } else {
                VStack(spacing: 1) {
                    Text(time)
                        .font(.system(size: 49, weight: .light))
                        .monospacedDigit().tracking(-1.8)
                        .contentTransition(.numericText(countsDown: running))
                    Text(running ? "REMAINING" : "DURATION")
                        .font(.system(size: 9, weight: .semibold)).tracking(2)
                        .foregroundStyle(.white.opacity(0.72))
                }
                .offset(y: -3)
            }
            Canvas { context, size in
                let radius = size.width / 2
                context.translateBy(x: radius, y: radius)
                for index in 0..<60 {
                    let major = index.isMultiple(of: 5)
                    var mark = Path()
                    mark.move(to: CGPoint(x: 0, y: -radius + 5))
                    mark.addLine(to: CGPoint(x: 0, y: -radius + (major ? 13 : 9)))
                    let luminance = major || contrast == .increased ? 0.75 : 0.33
                    context.stroke(mark, with: .color(.white.opacity(luminance)), lineWidth: major ? 1.5 : 1)
                    context.rotate(by: .degrees(6))
                }
            }
            if !recovery {
                Circle().trim(from: 0, to: fraction)
                    .stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .shadow(color: .white.opacity(0.55), radius: 5)
                Circle().fill(.white).frame(width: 6, height: 6)
                    .shadow(color: .white, radius: 4)
                    .offset(y: -100).rotationEffect(.degrees(360 * fraction))
            }
        }
        .frame(width: 200, height: 200)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: seconds)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(recovery ? "Recovery" : running ? "Time remaining" : "Session duration")
        .accessibilityValue(recovery ? "" : "\(seconds / 60) minutes, \(seconds % 60) seconds")
    }
}
