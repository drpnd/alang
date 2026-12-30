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
    @Environment(\.dynamicTypeSize) private var letters

    public init() {
        // the keyboard is followed from the start (AlangBarColumn)
        _ = AlangKeyboard.shared
    }

    public var body: some View {
        NavigationStack(path: $nav.path) {
            AlangViewBody(view: root)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background { AlangGround(view: root) }
                .navigationTitle(nav.title)
                .toolbar(nav.title.isEmpty ? .hidden : .visible, for: .navigationBar)
                .navigationDestination(for: Int64.self) { AlangPushed(id: $0) }
        }
        .preferredColorScheme(scheme)
        // an address of the app's scheme, or a universal link: the event
        // "url" (Alang.url)
        .onOpenURL { Alang.url($0) }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let u = activity.webpageURL { Alang.url(u) }
        }
        // the size of the window and of the letters (ios_info, "size")
        .background {
            GeometryReader { g in
                Color.clear
                    .onAppear { AlangHost.measured(size: g.size) }
                    .onChange(of: g.size) { _, size in AlangHost.measured(size: size) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: letters, initial: true) { _, type in AlangHost.measured(letters: type) }
        .onChange(of: nav.path) { old, new in
            for id in old where !new.contains(id) {
                AlangHost.closed(id)
            }
        }
        .sheet(item: $nav.sheet) { sheet in
            NavigationStack {
                if let v = AlangHost.views[sheet.id] {
                    AlangViewBody(view: v)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .background { AlangGround(view: v) }
                        .navigationTitle(sheet.title)
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .onChange(of: nav.sheet?.id) { old, new in
            if let old, old != new { AlangHost.closed(old) }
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
                .background { AlangGround(view: v) }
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
                .modifier(AlangStyle(styles: view.styles, kind: view.kind))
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

    /// The style "align" of a row and a flow: their views at the top, the
    /// bottom or the middle (the default).
    var rowAlign: VerticalAlignment {
        switch view.styles["align"] {
        case "top": return .top
        case "bottom": return .bottom
        default: return .center
        }
    }

    /// The style "align" of an "over": where its views lie on each other.
    var overAlign: Alignment {
        switch view.styles["align"] {
        case "topleading": return .topLeading
        case "top": return .top
        case "toptrailing": return .topTrailing
        case "leading": return .leading
        case "trailing": return .trailing
        case "bottomleading": return .bottomLeading
        case "bottom": return .bottom
        case "bottomtrailing": return .bottomTrailing
        default: return .center
        }
    }

    /// The style "lines" of a text: "1 2", the fewest and the most; it
    /// ends with … when there is more.
    var lines: (Int, Int)? {
        guard let text = view.styles["lines"] else { return nil }
        let n = text.split(separator: " ").compactMap { Int($0) }
        guard n.count == 2, n[0] >= 1, n[1] >= n[0] else { return nil }
        return (n[0], n[1])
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

    @ViewBuilder var content: some View {
        switch view.kind {
        case "column":
            if view.children.contains(where: { $0.kind == "bar" }) {
                // a bar stays at the bottom of the screen, above the keyboard
                // (or under it)
                AlangBarColumn(view: view, align: align, spacing: spacing)
            } else {
                VStack(alignment: align, spacing: spacing) {
                    ForEach(view.children) { AlangViewBody(view: $0) }
                }
            }
        case "bar":
            HStack(alignment: .bottom, spacing: view.styles["spacing"] == nil ? 8 : spacing) {
                ForEach(view.children) { AlangViewBody(view: $0) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            // its ground reaches the edges of the screen below it and at
            // its sides: iOS's material of bars, or the style "background"
            // in its place (and the picture of "behind" under that), which
            // goes on behind the keyboard, so that nothing of what scrolls
            // is seen beside the keys
            .alangIf(AlangColor(view.styles["background"] ?? "") == nil && AlangStyle.behind(view.styles) == nil) {
                $0.background(.bar)
            }
            .alangIf(AlangColor(view.styles["background"] ?? "") != nil) {
                $0.background { AlangColor(view.styles["background"]!)!.color.ignoresSafeArea() }
            }
            .alangIf(AlangStyle.behind(view.styles) != nil) {
                $0.background { AlangBehind(id: AlangStyle.behind(view.styles)!, corner: 0).ignoresSafeArea() }
            }
        case "talk":
            AlangTalk(view: view, spacing: view.styles["spacing"] == nil ? 8 : spacing, align: align)
        case "tabs":
            AlangTabs(view: view)
        case "split":
            AlangSplit(view: view)
        case "date":
            DatePicker(
                view.text,
                selection: Binding(
                    get: { Date(timeIntervalSince1970: view.value) },
                    set: {
                        view.value = $0.timeIntervalSince1970
                        AlangHost.fire(view, "change")
                    }),
                displayedComponents: view.styles["date"] == "date"
                    ? [.date] : view.styles["date"] == "time" ? [.hourAndMinute] : [.date, .hourAndMinute])
            // without a text, as wide as what is chosen
            .alangIf(view.text.isEmpty) { $0.labelsHidden().fixedSize() }
        case "row":
            HStack(alignment: rowAlign, spacing: spacing) {
                // a text before a spacer has the room that the others
                // leave before it breaks
                let spaced = view.children.contains { $0.kind == "spacer" }
                ForEach(view.children) { c in
                    AlangViewBody(view: c)
                        .layoutPriority(spaced && (c.kind == "text" || c.kind == "title") ? 1 : 0)
                }
            }
        case "flow":
            AlangFlow(
                spacing: view.styles["spacing"] == nil ? 8 : spacing,
                align: ["leading", "center", "trailing"].contains(view.styles["align"] ?? "") ? align : .leading,
                rowAlign: rowAlign
            ) {
                ForEach(view.children) { AlangViewBody(view: $0) }
            }
        case "over":
            // views on each other, the first at the bottom
            ZStack(alignment: overAlign) {
                ForEach(view.children) { AlangViewBody(view: $0) }
            }
        case "scroll":
            ScrollView {
                VStack(alignment: align, spacing: spacing) {
                    ForEach(view.children) { AlangViewBody(view: $0) }
                }
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        case "list":
            list
        case "text":
            Text(view.text).multilineTextAlignment(textAlign)
                .alangIf(view.styles["select"] == "1") { $0.textSelection(.enabled) }
                .alangIf(lines != nil) { $0.lineLimit(lines!.0...lines!.1) }
        case "title":
            Text(view.text).font(.largeTitle.bold()).multilineTextAlignment(textAlign)
                .alangIf(lines != nil) { $0.lineLimit(lines!.0...lines!.1) }
        case "image":
            if let picture = view.picture, view.styles["fill"] == "1",
                let w = Double(view.styles["width"] ?? ""), let h = Double(view.styles["height"] ?? ""),
                w > 0, h > 0
            {
                // the middle of the picture in the shape of the frame, so
                // that nothing stands over it (and VoiceOver's frame is
                // the frame)
                Image(decorative: AlangStyle.cut(picture, w / h), scale: 1)
                    .resizable()
            } else if let picture = view.picture, view.styles["fill"] != "1" {
                // the whole picture, with the round corners of "corner"
                // where it is (not those of its frame)
                Image(decorative: picture, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .alangIf(Double(view.styles["corner"] ?? "") != nil) {
                        $0.clipShape(RoundedRectangle(cornerRadius: CGFloat(Double(view.styles["corner"]!)!)))
                    }
            } else if let picture = view.picture {
                Image(decorative: picture, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: view.text.isEmpty ? "questionmark" : view.text)
            }
        case "scanner":
            AlangScanner(view: view)
        case "map":
            AlangMap(view: view)
        case "video":
            AlangVideo(view: view)
        case "button":
            if inList {
                Button(view.text) { AlangHost.fire(view, "tap") }
            } else {
                Button(view.text) { AlangHost.fire(view, "tap") }
                    .buttonStyle(.bordered)
            }
        case "field", "secure", "editor":
            AlangField(view: view)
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
            } else if let track = AlangColor(view.styles["background"] ?? "") {
                // the part that is not filled in the color of "background"
                ProgressView(value: min(view.value, view.high) - view.low, total: view.high - view.low)
                    .progressViewStyle(AlangTrack(track: track.color))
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
        .scrollDismissesKeyboard(.interactively)
        .alangIf(view.handlers["pull"] != nil) {
            $0.refreshable { await MainActor.run { AlangHost.fire(view, "pull") } }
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
        // the texts in it, or its label: one with a label is that button
        // also when nothing in it is read (a symbol, a drawing).
        content
            .disabled(!view.enabled)
            .alangIf(view.handlers["tap"] != nil && !AlangCommon.controls.contains(view.kind)) {
                $0.contentShape(Rectangle())
                    .onTapGesture { AlangHost.fire(view, "tap") }
                    .accessibilityElement(children: view.label.isEmpty ? .combine : .ignore)
                    .accessibilityAddTraits(.isButton)
            }
            // a picture with a label is one for VoiceOver, as large as it
            // is shown (cut); one without only adorns
            .alangIf(view.kind == "image" && view.picture != nil && !view.label.isEmpty) {
                $0.accessibilityElement(children: .ignore).accessibilityAddTraits(.isImage)
            }
            // the label of a field is its grey text, unless it has a hint
            .alangIf(!view.label.isEmpty && (!["field", "secure"].contains(view.kind) || !view.hint.isEmpty)) {
                $0.accessibilityLabel(Text(view.label))
            }
            // what VoiceOver is told: a heading, the one chosen, nothing
            .alangIf(view.styles["heading"] == "1") { $0.accessibilityAddTraits(.isHeader) }
            .alangIf(view.styles["chosen"] == "1") { $0.accessibilityAddTraits(.isSelected) }
            // a switch of the program's own, on or off
            .alangIf(view.styles["on"] == "1" || view.styles["off"] == "1") {
                $0.accessibilityAddTraits(.isToggle)
                    .accessibilityValue(Text(view.styles["on"] == "1" ? "1" : "0"))
            }
            .alangIf(view.styles["hidden"] == "1") { $0.accessibilityHidden(true) }
            .alangIf(!view.acts.isEmpty) {
                $0.contextMenu { acts }
                    .accessibilityActions { acts }
            }
            .alangIf(!view.acts.isEmpty && (view.parent?.kind == "list" || view.parent?.kind == "section")) {
                $0.swipeActions(edge: .trailing, allowsFullSwipe: false) { acts }
            }
    }

    /// The acts of ios_acts, each a button whose number is the value.
    @ViewBuilder var acts: some View {
        ForEach(Array(view.acts.enumerated()), id: \.offset) { i, name in
            Button(name) {
                view.value = Double(i)
                AlangHost.fire(view, "act")
            }
        }
    }
}

/// A conversation: a column in a scroll that begins at its end, draws
/// only the children in view, keeps its place while children come before
/// or after what is seen, follows the end while it is there, and says
/// "top" and "end" when one comes near them.  Children that are fewer
/// than the room stand at its lower end: SwiftUI puts the room above them
/// into the top inset, and there is nothing to scroll then.
struct AlangTalk: View {
    @ObservedObject var view: AlangView
    let spacing: CGFloat
    let align: HorizontalAlignment
    @State private var position = ScrollPosition(idType: Int64.self)
    @State private var near = [false, true]
    @State private var nearEnd = true
    @State private var lastSeen = true
    @State private var scroll = Scroll()
    @Environment(\.scenePhase) private var scene

    /// Where the scroll is, as far as the talk cares: near its top, near
    /// its end, at its end, and the height of its room.
    struct Place: Equatable {
        var nearTop = false
        var nearEnd = false
        var atEnd = true
        var height: CGFloat = 0
    }

    /// The last geometry of the scroll and whether it stands still, kept
    /// without drawing the talk again.
    final class Scroll {
        var geometry: ScrollGeometry?
        var still = true
    }

    /// The offsets there are, from the top to the end.  The insets have
    /// the safe area and, while the children are fewer than the room
    /// (containerSize, without the safe area), the room above them.
    static func range(_ g: ScrollGeometry) -> ClosedRange<CGFloat> {
        let low = -g.contentInsets.top
        return low...(low + max(g.contentSize.height - g.containerSize.height, 0))
    }

    /// Whether all children have room, so that there is nothing to scroll.
    static func fits(_ g: ScrollGeometry) -> Bool {
        g.contentSize.height <= g.containerSize.height + 0.5
    }

    /// To the end: to the last child, or, where all children have room, to
    /// the edge (a scroll to a child would ask for an offset below the
    /// lowest, about as large as the room above them).
    func toEnd() {
        if let g = scroll.geometry, Self.fits(g) {
            position.scrollTo(edge: .bottom)
        } else if let last = view.children.last?.id {
            position.scrollTo(id: last, anchor: .bottom)
        }
    }

    /// An offset outside of those there are is put right, to the nearer
    /// edge, while nobody scrolls and nothing moves it: SwiftUI leaves one
    /// there as the talk is first drawn, after a scroll to a child near
    /// the end, and when a child came as the app was coming to the front
    /// again.
    func putRight() {
        DispatchQueue.main.async {
            guard let g = scroll.geometry, scroll.still else { return }
            let r = Self.range(g)
            if g.contentOffset.y < r.lowerBound - 1 {
                position.scrollTo(edge: Self.fits(g) ? .bottom : .top)
            } else if g.contentOffset.y > r.upperBound + 1 {
                position.scrollTo(edge: .bottom)
            }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: align, spacing: spacing) {
                ForEach(view.children) { AlangViewBody(view: $0).id($0.id) }
            }
            .scrollTargetLayout()
            .padding(.vertical, 8)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .alignment)
        .scrollPosition($position)
        // dragging it puts the keyboard away
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, g in
            scroll.geometry = g
            if scroll.still { putRight() }
        }
        .onScrollPhaseChange { _, phase in
            scroll.still = phase == .idle
            if phase == .idle { putRight() }
        }
        .onChange(of: scene) { _, phase in
            if phase == .active { putRight() }
        }
        .onScrollGeometryChange(for: Place.self) { g in
            let top = g.contentOffset.y + g.contentInsets.top
            let bottom = Self.range(g).upperBound - g.contentOffset.y
            return Place(nearTop: top < 600, nearEnd: bottom < 600, atEnd: bottom < 60, height: g.containerSize.height)
        } action: { old, new in
            // the room got smaller or larger (the keyboard came or went)
            // while the end was in sight: it stays in sight; a talk that was
            // scrolled up stays where it is
            if new.height != old.height, old.height > 0, old.atEnd || lastSeen, !view.children.isEmpty {
                toEnd()
                return
            }
            nearEnd = new.atEnd
            view.atEnd = nearEnd || lastSeen
            if new.nearTop && !near[0] { AlangHost.fire(view, "top") }
            if new.nearEnd && !near[1] { AlangHost.fire(view, "end") }
            near = [new.nearTop, new.nearEnd]
        }
        .onScrollTargetVisibilityChange(idType: Int64.self, threshold: 0.2) { ids in
            view.seen = ids
            // the sizes of what is not drawn are guesses, so the end is in
            // view when the last child is
            lastSeen = ids.last != nil && ids.last == view.children.last?.id
            view.atEnd = nearEnd || lastSeen
        }
        .onChange(of: view.children.count) { _, _ in
            // children came, above or below, while the end was in view: it
            // stays in view
            if view.atEnd, !view.children.isEmpty { toEnd() }
        }
        .onChange(of: view.scrollTarget.1) { _, _ in
            let (id, count) = view.scrollTarget
            guard view.children.contains(where: { $0.id == id }) else { return }
            // all children have room: they are all in view already
            if let g = scroll.geometry, Self.fits(g) {
                position.scrollTo(edge: .bottom)
                return
            }
            withAnimation {
                position.scrollTo(id: id, anchor: .center)
            } completion: {
                // the way there was reckoned with the guessed heights of
                // what was not drawn: once more, now that they are known
                if view.scrollTarget.1 == count { position.scrollTo(id: id, anchor: .center) }
            }
        }
    }
}

/// Screens beside each other, each with a symbol, a text and a number
/// (the styles "symbol", "tab" and "badge" of each child).
struct AlangTabs: View {
    @ObservedObject var view: AlangView

    var body: some View {
        TabView(
            selection: Binding(
                get: { Int(view.value) },
                set: {
                    view.value = Double($0)
                    AlangHost.fire(view, "change")
                })
        ) {
            ForEach(Array(view.children.enumerated()), id: \.element.id) { i, c in
                AlangViewBody(view: c)
                    .tabItem {
                        Label(c.styles["tab"] ?? c.text, systemImage: c.styles["symbol"] ?? "circle")
                    }
                    .badge(Int(c.styles["badge"] ?? "") ?? 0)
                    .tag(i)
            }
        }
    }
}

/// Two columns where there is room (a wide screen: an iPad, a large iPhone
/// turned), else the first one, or the second when the value is 1.
struct AlangSplit: View {
    @ObservedObject var view: AlangView
    @Environment(\.horizontalSizeClass) private var size

    var body: some View {
        let c = view.children
        if size == .regular && c.count >= 2 {
            HStack(spacing: 0) {
                AlangViewBody(view: c[0]).frame(width: 340).frame(maxHeight: .infinity, alignment: .top)
                Divider()
                AlangViewBody(view: c[1]).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        } else if !c.isEmpty {
            AlangViewBody(view: c[view.value >= 1 && c.count > 1 ? 1 : 0])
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

/// ios_style: font, weight, color, width, height, fill, padding,
/// background, behind, border, corner.  A bar draws its background and
/// picture itself (to the edges of the screen), and a progress takes its
/// color as its tint and its background as the part not filled.
struct AlangStyle: ViewModifier {
    let styles: [String: String]
    var kind = ""

    func body(content: Content) -> some View {
        content
            .alangIf(font != nil) { $0.font(font) }
            .alangIf(AlangStyle.weight(styles["weight"]) != nil) {
                $0.fontWeight(AlangStyle.weight(styles["weight"]))
            }
            .alangIf(color("color") != nil) { $0.foregroundStyle(color("color")!) }
            .alangIf(kind == "progress" && color("color") != nil) { $0.tint(color("color")!) }
            .alangIf(number("width") != nil || number("height") != nil) {
                $0.frame(width: number("width"), height: number("height"))
            }
            // a picture that fills its frame is cut there
            .alangIf(styles["fill"] == "1") {
                $0.clipShape(RoundedRectangle(cornerRadius: number("corner") ?? 0))
            }
            .alangIf(AlangStyle.insets(styles["padding"]) != nil) {
                $0.padding(AlangStyle.insets(styles["padding"])!)
            }
            .alangIf(color("background") != nil && kind != "bar" && kind != "progress") {
                $0.background(
                    RoundedRectangle(cornerRadius: number("corner") ?? 0)
                        .fill(color("background")!))
            }
            // a picture under the background (which lies over it)
            .alangIf(AlangStyle.behind(styles) != nil && kind != "bar") {
                $0.background { AlangBehind(id: AlangStyle.behind(styles)!, corner: number("corner") ?? 0) }
            }
            .alangIf(AlangStyle.border(styles["border"]) != nil) {
                $0.overlay(
                    RoundedRectangle(cornerRadius: number("corner") ?? 0)
                        .strokeBorder(AlangStyle.border(styles["border"])!.1,
                            lineWidth: AlangStyle.border(styles["border"])!.0))
            }
    }

    /// The style "padding": one number for every side; two for top and
    /// bottom, then the sides; three for top, the sides, bottom; four for
    /// top, right, bottom, left, as in CSS.  nil for anything else.
    static func insets(_ text: String?) -> EdgeInsets? {
        guard let text else { return nil }
        let words = text.split(separator: " ")
        let n = words.compactMap { Double($0) }.map { CGFloat($0) }
        guard n.count == words.count, n.allSatisfy({ $0 >= 0 }) else { return nil }
        switch n.count {
        case 1: return EdgeInsets(top: n[0], leading: n[0], bottom: n[0], trailing: n[0])
        case 2: return EdgeInsets(top: n[0], leading: n[1], bottom: n[0], trailing: n[1])
        case 3: return EdgeInsets(top: n[0], leading: n[1], bottom: n[2], trailing: n[1])
        case 4: return EdgeInsets(top: n[0], leading: n[3], bottom: n[2], trailing: n[1])
        default: return nil
        }
    }

    /// The style "border": "1 #d0d6da/#30383d", the width of the line in
    /// points and its color (of light and dark).
    static func border(_ text: String?) -> (CGFloat, Color)? {
        guard let text else { return nil }
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let space = t.firstIndex(of: " "), let w = Double(t[..<space]), w >= 0,
            let c = AlangColor(String(t[t.index(after: space)...]))
        else { return nil }
        return (CGFloat(w), c.color)
    }

    /// The middle of the picture in the shape of width / height: what
    /// "fill" shows of it in a frame of that shape.
    static func cut(_ picture: CGImage, _ shape: Double) -> CGImage {
        let w = Double(picture.width)
        let h = Double(picture.height)
        var r = CGRect(x: 0, y: 0, width: w, height: h)
        if w / h > shape {
            r.size.width = (h * shape).rounded()
            r.origin.x = ((w - r.width) / 2).rounded(.down)
        } else {
            r.size.height = (w / shape).rounded()
            r.origin.y = ((h - r.height) / 2).rounded(.down)
        }
        return picture.cropping(to: r) ?? picture
    }

    /// The style "behind": the number of an image view whose picture is
    /// the ground of the view.
    static func behind(_ styles: [String: String]) -> Int64? {
        guard let s = styles["behind"], let id = Int64(s.trimmingCharacters(in: .whitespaces)), id > 0
        else { return nil }
        return id
    }

    /// The style "weight" of the letters.
    static func weight(_ text: String?) -> Font.Weight? {
        switch text {
        case "regular": return .regular
        case "medium": return .medium
        case "semibold": return .semibold
        case "bold": return .bold
        default: return nil
        }
    }

    var font: Font? {
        switch styles["font"] {
        case "largetitle": return .largeTitle
        case "title": return .title
        case "title2": return .title2
        case "title3": return .title3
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
