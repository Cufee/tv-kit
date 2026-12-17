import SwiftUI
import TVPlayerKit

@main
struct Horizons: App {
    @State private var session: DemoSession?

    var body: some Scene {
        WindowGroup {
            VStack(alignment: .leading, spacing: 28) {
                Text("Horizons")
                    .font(.largeTitle.bold())
                    .padding(.leading, TVStyle.edge)
                shelf("Daybreak", scenes: [("First Light", 0.62), ("Coral Ridge", 0.93), ("High Tide", 0.54), ("Cloud Forest", 0.4)])
                shelf("After Sunset", scenes: [("Last Ember", 0.04), ("Blue Hour", 0.57), ("Northern Sky", 0.46), ("Moonrise", 0.76)])
            }
            .padding(.top, 56)
            .ignoresSafeArea()
            .background(Color(white: 0.07).ignoresSafeArea())
            .preferredColorScheme(.dark)
            .fullScreenCover(item: $session) { item in
                PlayerScreen(session: item) { _, _ in
                    EmptyView()
                } overlay: { _ in
                    Landscape(hue: item.hue)
                }
                .task { await item.runClock() }
            }
        }
    }

    private func shelf(_ title: String, scenes: [(name: String, hue: Double)]) -> some View {
        TVShelf(title) {
            ForEach(scenes, id: \.name) { scene in
                Button {
                    session = DemoSession(title: scene.name, hue: scene.hue) { session = nil }
                } label: {
                    TVCardLabel(size: TVStyle.thumbSize, cornerRadius: TVStyle.cardRadius) {
                        Landscape(hue: scene.hue)
                    } caption: {
                        Text(scene.name).font(TVStyle.cardTitle)
                    }
                }
                .tvButtonStyle(.borderless)
            }
        }
    }
}

/// Both the card and the player draw the same still without loading any media.
struct Landscape: View {
    let hue: Double

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let sky = Color(hue: hue, saturation: 0.72, brightness: 0.72)
            let glow = Color(hue: (hue + 0.13).truncatingRemainder(dividingBy: 1), saturation: 0.48, brightness: 1)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [sky, glow, .white]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.8)))
            let sun = CGRect(x: w * (0.38 + 0.22 * sin(hue * 16)), y: h * 0.2, width: h * 0.36, height: h * 0.36)
            context.fill(Path(ellipseIn: sun), with: .color(.white.opacity(0.9)))
            for layer in 0..<5 {
                let depth = Double(layer)
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: h))
                for column in 0...200 {
                    let x = Double(column) / 200
                    let phase = hue * 30 + depth * 4 + x * (5 + depth)
                    let y = 0.47 + 0.1 * depth + 0.09 * sin(phase) + 0.025 * cos(phase * 3)
                    ridge.addLine(to: CGPoint(x: x * w, y: y * h))
                }
                ridge.addLine(to: CGPoint(x: w, y: h))
                context.fill(ridge, with: .color(Color(hue: hue, saturation: 0.62, brightness: 0.7 - depth * 0.13)))
            }
        }
        .ignoresSafeArea()
    }
}
