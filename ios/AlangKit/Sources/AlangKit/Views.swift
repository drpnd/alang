// SwiftUI for the views of the program (AlangView): AlangScreen shows the
// screen that lib/ios.al builds, and each kind of view becomes a control
// of SwiftUI.

import SwiftUI

/// The screen of the program: ios_root and what is in it.
public struct AlangScreen: View {
    public init() {}

    public var body: some View {
        AlangViewBody(view: AlangHost.root)
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct AlangViewBody: View {
    @ObservedObject var view: AlangView

    var body: some View {
        content.modifier(AlangStyle(styles: view.styles))
    }

    @ViewBuilder var content: some View {
        switch view.kind {
        case "column":
            VStack(spacing: 12) {
                ForEach(view.children) { AlangViewBody(view: $0) }
            }
        case "row":
            HStack(spacing: 12) {
                ForEach(view.children) { AlangViewBody(view: $0) }
            }
        case "text":
            Text(view.text)
        case "title":
            Text(view.text).font(.largeTitle.bold())
        case "button":
            Button(view.text) { AlangHost.fire(view, "tap") }
                .buttonStyle(.bordered)
        case "slider":
            Slider(
                value: Binding(
                    get: { view.value },
                    set: { view.value = $0; AlangHost.fire(view, "change") }),
                in: view.low...view.high)
        case "toggle":
            Toggle(
                view.text,
                isOn: Binding(
                    get: { view.value != 0 },
                    set: { view.value = $0 ? 1 : 0; AlangHost.fire(view, "change") }))
        case "field":
            TextField(
                "",
                text: Binding(
                    get: { view.text },
                    set: { view.text = $0; AlangHost.fire(view, "change") }))
                .textFieldStyle(.roundedBorder)
        case "canvas":
            AlangCanvas(view: view)
        case "spacer":
            Spacer()
        default:
            EmptyView()
        }
    }
}

/// A picture of pixels, as large as it fits, with sharp pixels; touches
/// are given to the program in its pixels.
struct AlangCanvas: View {
    @ObservedObject var view: AlangView
    @State private var down = false

    var body: some View {
        let w = CGFloat(max(view.width, 1))
        let h = CGFloat(max(view.height, 1))
        GeometryReader { geo in
            let scale = min(geo.size.width / w, geo.size.height / h)
            let left = (geo.size.width - w * scale) / 2
            let top = (geo.size.height - h * scale) / 2
            ZStack {
                if let image = view.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: w * scale, height: h * scale)
                } else {
                    Color.clear
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        AlangHost.touchX = Double((g.location.x - left) / scale)
                        AlangHost.touchY = Double((g.location.y - top) / scale)
                        AlangHost.fire(view, down ? "touchmove" : "touchdown")
                        down = true
                    }
                    .onEnded { g in
                        AlangHost.touchX = Double((g.location.x - left) / scale)
                        AlangHost.touchY = Double((g.location.y - top) / scale)
                        down = false
                        AlangHost.fire(view, "touchup")
                        if abs(g.translation.width) < 4 && abs(g.translation.height) < 4 {
                            AlangHost.fire(view, "tap")
                        }
                    })
        }
        .aspectRatio(w / h, contentMode: .fit)
        .accessibilityLabel(view.text)
    }
}

/// ios_style: color, background, font and padding.
struct AlangStyle: ViewModifier {
    let styles: [String: String]

    func body(content: Content) -> some View {
        content
            .font(font)
            .foregroundStyle(color(styles["color"]) ?? Color.primary)
            .padding(CGFloat(Double(styles["padding"] ?? "") ?? 0))
            .background(color(styles["background"]) ?? Color.clear)
    }

    var font: Font? {
        switch styles["font"] {
        case "title": return .title
        case "headline": return .headline
        case "body": return .body
        case "caption": return .caption
        case "mono": return .body.monospaced()
        default: return nil
        }
    }

    func color(_ text: String?) -> Color? {
        guard let text, text.hasPrefix("#"), text.count == 7,
            let n = UInt32(text.dropFirst(), radix: 16)
        else { return nil }
        return Color(
            red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255,
            blue: Double(n & 255) / 255)
    }
}
