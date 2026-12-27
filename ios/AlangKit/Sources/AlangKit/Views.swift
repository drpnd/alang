// SwiftUI for the views of the program (AlangView): AlangScreen shows the
// screens that lib/ios.al builds, and each kind of view becomes a control
// of SwiftUI, so that an app looks and behaves like any other on iOS,
// with VoiceOver, Dynamic Type and dark mode.

import SwiftUI

#if canImport(CAlang)
import CAlang
#endif

/// The screen of the program: ios_root, the screens of ios_push above it,
/// and the alerts of ios_alert.
public struct AlangScreen: View {
    @ObservedObject private var nav = AlangHost.nav
    @ObservedObject private var root = AlangHost.root

    public init() {}

    public var body: some View {
        NavigationStack(path: $nav.path) {
            AlangViewBody(view: root)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .navigationTitle(nav.title)
                .toolbar(nav.title.isEmpty ? .hidden : .visible, for: .navigationBar)
                .navigationDestination(for: Int64.self) { AlangPushed(id: $0) }
        }
        .preferredColorScheme(scheme)
        .onChange(of: nav.path) { old, new in
            for id in old where !new.contains(id) {
                AlangHost.closed(id)
            }
        }
        .alert(
            nav.alert?.title ?? "",
            // the buttons take the alert away themselves
            isPresented: Binding(get: { nav.alert != nil }, set: { _ in }),
            presenting: nav.alert
        ) { a in
            if a.f != 0 {
                Button("Cancel", role: .cancel) {
                    nav.alert = nil
                    ios_call(a.f, 0)
                }
                Button("OK") {
                    nav.alert = nil
                    ios_call(a.f, 1)
                }
            } else {
                Button("OK") { nav.alert = nil }
            }
        } message: { a in
            Text(a.message)
        }
    }

    var scheme: ColorScheme? {
        switch root.styles["scheme"] {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }
}

/// A screen of ios_push.
struct AlangPushed: View {
    let id: Int64

    var body: some View {
        if let v = AlangHost.views[id] {
            AlangViewBody(view: v)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .navigationTitle(AlangHost.nav.titles[id] ?? "")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct AlangViewBody: View {
    @ObservedObject var view: AlangView

    var body: some View {
        if view.kind == "section" {
            // a section has no style: a List takes it apart into rows
            Section {
                AlangRows(view: view, list: view.parent)
            } header: {
                if !view.text.isEmpty {
                    Text(view.text)
                }
            }
        } else {
            content
                .modifier(AlangStyle(styles: view.styles))
                .modifier(AlangCommon(view: view))
        }
    }

    var spacing: CGFloat {
        CGFloat(Double(view.styles["spacing"] ?? "") ?? 12)
    }

    var align: HorizontalAlignment {
        switch view.styles["align"] {
        case "leading": return .leading
        case "trailing": return .trailing
        default: return .center
        }
    }

    var textAlign: TextAlignment {
        switch view.styles["align"] {
        case "leading": return .leading
        case "trailing": return .trailing
        default: return .center
        }
    }

    /// In a list a control has the look of a row.
    var inList: Bool {
        view.parent?.kind == "list" || view.parent?.kind == "section"
    }

    /// A binding of the value that calls "change" when the user moves it.
    var value: Binding<Double> {
        Binding(
            get: { view.value },
            set: {
                view.value = $0
                AlangHost.fire(view, "change")
            })
    }

    var text: Binding<String> {
        Binding(
            get: { view.text },
            set: {
                view.text = $0
                AlangHost.fire(view, "change")
            })
    }

    @ViewBuilder var content: some View {
        switch view.kind {
        case "column":
            VStack(alignment: align, spacing: spacing) {
                ForEach(view.children) { AlangViewBody(view: $0) }
            }
        case "row":
            HStack(spacing: spacing) {
                ForEach(view.children) { AlangViewBody(view: $0) }
            }
        case "scroll":
            ScrollView {
                VStack(alignment: align, spacing: spacing) {
                    ForEach(view.children) { AlangViewBody(view: $0) }
                }
                .frame(maxWidth: .infinity)
            }
        case "list":
            list
        case "text":
            Text(view.text).multilineTextAlignment(textAlign)
        case "title":
            Text(view.text).font(.largeTitle.bold()).multilineTextAlignment(textAlign)
        case "image":
            Image(systemName: view.text.isEmpty ? "questionmark" : view.text)
        case "button":
            if inList {
                Button(view.text) { AlangHost.fire(view, "tap") }
            } else {
                Button(view.text) { AlangHost.fire(view, "tap") }
                    .buttonStyle(.bordered)
            }
        case "field":
            TextField(view.label, text: text)
                .onSubmit { AlangHost.fire(view, "submit") }
                .textFieldStyle(.roundedBorder)
                .alangContent(view.styles["content"])
        case "secure":
            SecureField(view.label, text: text)
                .onSubmit { AlangHost.fire(view, "submit") }
                .textFieldStyle(.roundedBorder)
                .alangContent(view.styles["content"])
        case "editor":
            TextEditor(text: text)
                .frame(minHeight: 100)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4)))
        case "toggle":
            Toggle(
                view.text,
                isOn: Binding(
                    get: { view.value != 0 },
                    set: {
                        view.value = $0 ? 1 : 0
                        AlangHost.fire(view, "change")
                    }))
        case "slider":
            if view.step > 0 {
                Slider(value: value, in: view.low...view.high, step: view.step)
            } else {
                Slider(value: value, in: view.low...view.high)
            }
        case "stepper":
            Stepper(
                view.text, value: value, in: view.low...view.high,
                step: view.step > 0 ? view.step : 1)
        case "picker":
            picker
        case "progress":
            if view.value < view.low {
                ProgressView()
            } else {
                ProgressView(value: min(view.value, view.high) - view.low, total: view.high - view.low)
            }
        case "canvas":
            AlangCanvas(view: view)
        case "divider":
            Divider()
        case "spacer":
            Spacer()
        default:
            EmptyView()
        }
    }

    @ViewBuilder var list: some View {
        let l = List {
            AlangRows(view: view, list: view)
        }
        switch view.styles["list"] {
        case "plain": l.listStyle(.plain)
        case "grouped": l.listStyle(.grouped)
        default: l.listStyle(.insetGrouped)
        }
    }

    @ViewBuilder var picker: some View {
        let p = Picker(
            view.text,
            selection: Binding(
                get: { Int(view.value) },
                set: {
                    view.value = Double($0)
                    AlangHost.fire(view, "change")
                })
        ) {
            ForEach(view.options.indices, id: \.self) { Text(view.options[$0]).tag($0) }
        }
        switch view.styles["picker"] {
        case "segmented": p.pickerStyle(.segmented)
        case "wheel": p.pickerStyle(.wheel)
        case "inline": p.pickerStyle(.inline)
        default: p.pickerStyle(.menu)
        }
    }
}

/// The rows of a list or a section; a list with a handler of "delete"
/// lets the user swipe a row away.
struct AlangRows: View {
    @ObservedObject var view: AlangView
    let list: AlangView?

    var body: some View {
        ForEach(view.children) { AlangViewBody(view: $0) }
            .onDelete(perform: delete)
    }

    var delete: ((IndexSet) -> Void)? {
        guard let list, list.kind == "list", list.handlers["delete"] != nil else { return nil }
        let rows = view.children
        return { places in
            for i in places where i < rows.count {
                AlangHost.fire(list, "delete", rows[i].id)
            }
        }
    }
}

/// What every view has: ios_set_enabled, ios_set_label, and "tap" for
/// views that are no controls of their own.
struct AlangCommon: ViewModifier {
    @ObservedObject var view: AlangView

    static let controls: Set<String> = [
        "button", "canvas", "field", "secure", "editor", "toggle", "slider", "stepper", "picker",
    ]

    func body(content: Content) -> some View {
        // A view that is tapped is one button for VoiceOver, which reads
        // the texts in it, or its label.
        content
            .disabled(!view.enabled)
            .alangIf(view.handlers["tap"] != nil && !AlangCommon.controls.contains(view.kind)) {
                $0.contentShape(Rectangle())
                    .onTapGesture { AlangHost.fire(view, "tap") }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
            }
            .alangIf(!view.label.isEmpty && view.kind != "field" && view.kind != "secure") {
                $0.accessibilityLabel(Text(view.label))
            }
    }
}

/// A picture of the size of ios_canvas, as large as it fits: the pixels
/// of ios_pixels, sharp, and over them the shapes and texts.  Touches are
/// given to the program in the units of the canvas.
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
                }
                Canvas { context, _ in
                    context.scaleBy(x: scale, y: scale)
                    for op in view.drawing {
                        draw(op, in: &context)
                    }
                }
                .frame(width: w * scale, height: h * scale)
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
        .accessibilityElement()
        .accessibilityLabel(Text(view.label.isEmpty ? view.text : view.label))
    }

    func draw(_ op: AlangDraw, in context: inout GraphicsContext) {
        switch op {
        case let .rect(r, c):
            context.fill(Path(r), with: .color(c))
        case let .circle(p, r, c):
            context.fill(
                Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                with: .color(c))
        case let .line(a, b, width, c):
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            context.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: width, lineCap: .round))
        case let .text(s, p, f, c):
            context.draw(
                Text(s).font(f.font).foregroundColor(c),
                at: CGPoint(x: p.x, y: p.y - f.ascender), anchor: .topLeading)
        }
    }
}

/// ios_style: font, color, width, height, padding, background, corner.
struct AlangStyle: ViewModifier {
    let styles: [String: String]

    func body(content: Content) -> some View {
        content
            .alangIf(font != nil) { $0.font(font) }
            .alangIf(color("color") != nil) { $0.foregroundStyle(color("color")!) }
            .alangIf(number("width") != nil || number("height") != nil) {
                $0.frame(width: number("width"), height: number("height"))
            }
            .alangIf(number("padding") != nil) { $0.padding(number("padding")!) }
            .alangIf(color("background") != nil) {
                $0.background(
                    RoundedRectangle(cornerRadius: number("corner") ?? 0)
                        .fill(color("background")!))
            }
    }

    var font: Font? {
        switch styles["font"] {
        case "largetitle": return .largeTitle
        case "title": return .title
        case "headline": return .headline
        case "subheadline": return .subheadline
        case "body": return .body
        case "callout": return .callout
        case "caption": return .caption
        case "footnote": return .footnote
        case "mono": return .body.monospaced()
        default: return nil
        }
    }

    func number(_ name: String) -> CGFloat? {
        guard let s = styles[name], let n = Double(s) else { return nil }
        return CGFloat(n)
    }

    func color(_ name: String) -> Color? {
        guard let s = styles[name] else { return nil }
        return AlangColor(s)?.color
    }
}

extension View {
    /// The view changed by f when c holds, else as it is.
    @ViewBuilder
    func alangIf<V: View>(_ c: Bool, _ f: (Self) -> V) -> some View {
        if c {
            f(self)
        } else {
            self
        }
    }
}

extension View {
    /// What a field holds (the style "content"), for the keyboard and
    /// autofill: a username field offers passkeys (ios_passkey_get with
    /// autofill) and passwords.
    @ViewBuilder
    func alangContent(_ content: String?) -> some View {
        switch content {
        case "username":
            self.textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
        case "email":
            self.textContentType(.emailAddress).keyboardType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        case "password":
            self.textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
        case "newpassword":
            self.textContentType(.newPassword).textInputAutocapitalization(.never).autocorrectionDisabled()
        case "code":
            self.textContentType(.oneTimeCode).keyboardType(.numberPad)
        case "url":
            self.textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        case "phone":
            self.textContentType(.telephoneNumber).keyboardType(.phonePad)
        default:
            self
        }
    }
}
