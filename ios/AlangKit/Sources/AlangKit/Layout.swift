// What a view of AlangKit says beyond its kind (request 56D): a row whose
// views go on in the next line (the kind "flow"), the fields that
// ios_focus puts the cursor into, the color of a screen to its edges, the
// size of the window and of the letters (ios_info, the event "size"), and
// what VoiceOver says out of turn (ios_say).

import SwiftUI
import UIKit

#if canImport(CAlang)
import CAlang
#endif

/// The color of the style "background" of a screen (the root, a screen of
/// ios_push, a sheet) to the edges of the screen: behind the clock and
/// under the bar at the bottom.
struct AlangGround: View {
    @ObservedObject var view: AlangView

    var body: some View {
        if let s = view.styles["background"], let c = AlangColor(s) {
            c.color.ignoresSafeArea()
        }
    }
}

/// A field, a secure field or an editor.  ios_focus puts the cursor into
/// it, and ios_focus(0) out of any; a field that grows ("lines") and an
/// editor have "submit" for command-return on a keyboard.
struct AlangField: View {
    @ObservedObject var view: AlangView
    @ObservedObject private var nav = AlangHost.nav
    @FocusState private var focused: Bool

    var body: some View {
        field
            .focused($focused)
            .onAppear {
                if nav.focus == view.id { focused = true }
            }
            .onChange(of: nav.focusCount) { _, _ in focused = nav.focus == view.id }
            .onChange(of: focused) { _, now in
                if now {
                    nav.focus = view.id
                } else if nav.focus == view.id {
                    nav.focus = 0
                }
            }
    }

    /// A binding of the text that calls "change" when the user writes.
    var text: Binding<String> {
        Binding(
            get: { view.text },
            set: {
                view.text = $0
                AlangHost.fire(view, "change")
            })
    }

    /// The style "lines" of a field: "1 6", the fewest and the most.
    var lines: (Int, Int)? {
        guard let text = view.styles["lines"] else { return nil }
        let n = text.split(separator: " ").compactMap { Int($0) }
        guard n.count == 2, n[0] >= 1, n[1] >= n[0] else { return nil }
        return (n[0], n[1])
    }

    /// The grey text of an empty field: its hint (ios_set_hint), else its
    /// label, which VoiceOver says.
    var prompt: Text? {
        view.hint.isEmpty ? nil : Text(view.hint)
    }

    /// The style "edge" = "0": no frame and no ground of its own.
    var plain: Bool {
        view.styles["edge"] == "0"
    }

    @ViewBuilder var field: some View {
        if view.kind == "secure" {
            SecureField(view.label, text: text, prompt: prompt)
                .onSubmit { AlangHost.fire(view, "submit") }
                .alangEdge(plain)
                .alangContent(view.styles["content"])
        } else if view.kind == "editor" {
            TextEditor(text: text)
                .frame(minHeight: 100)
                .alangIf(plain) { $0.scrollContentBackground(.hidden) }
                .alangIf(!plain) {
                    $0.overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.4)))
                }
                .onKeyPress(.return, phases: .down, action: commandReturn)
        } else if let (low, high) = lines {
            // a field that grows between two numbers of lines, then
            // scrolls; return is a new line, command-return sends.  It is an
            // editor: a TextField with axis .vertical ends the input at the
            // return of a keyboard with keys, and drops a word that is being
            // composed with it
            AlangGrowing(view: view, text: text, low: low, high: high, plain: plain)
                .alangContent(view.styles["content"])
                .onKeyPress(.return, phases: .down, action: commandReturn)
        } else {
            TextField(view.label, text: text, prompt: prompt)
                .onSubmit { AlangHost.fire(view, "submit") }
                .alangEdge(plain)
                .alangContent(view.styles["content"])
        }
    }

    /// Return with the command key: "submit".
    func commandReturn(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.contains(.command) else { return .ignored }
        AlangHost.fire(view, "submit")
        return .handled
    }
}

/// A field that grows from low lines to high as the person writes, then
/// scrolls: a TextEditor, as high as a hidden Text of the same words
/// within those lines.  Return is a new line from any keyboard, and goes to
/// the input method while a word is composed (it takes the word over);
/// the grey text of an empty field is its hint, else its label.
struct AlangGrowing: View {
    @ObservedObject var view: AlangView
    let text: Binding<String>
    let low: Int
    let high: Int
    let plain: Bool

    /// The room around the words in the editor: the inset of its text
    /// container and the padding of a line in it.
    static let across: CGFloat = 5
    static let down: CGFloat = 8

    var body: some View {
        let words = text.wrappedValue
        // a last line that is empty is a line too
        let measure = words.isEmpty || words.hasSuffix("\n") ? words + " " : words
        Text(measure)
            .lineLimit(low...high)
            .padding(.horizontal, Self.across)
            .padding(.vertical, Self.down)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hidden()
            .overlay {
                TextEditor(text: text)
                    .scrollContentBackground(.hidden)
            }
            .overlay(alignment: .topLeading) {
                if words.isEmpty {
                    Text(view.hint.isEmpty ? view.label : view.hint)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .padding(.horizontal, Self.across)
                        .padding(.vertical, Self.down)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .alangIf(!plain) {
                $0.padding(.horizontal, 2)
                    .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(uiColor: .systemGray4), lineWidth: 0.5))
            }
            // the label for VoiceOver, which a TextField has from its title
            .alangIf(!view.label.isEmpty && view.hint.isEmpty) {
                $0.accessibilityLabel(Text(view.label))
            }
    }
}

extension View {
    /// A field with a frame of its own, or plain (the style "edge" = "0").
    @ViewBuilder
    func alangEdge(_ plain: Bool) -> some View {
        if plain {
            self.textFieldStyle(.plain)
        } else {
            self.textFieldStyle(.roundedBorder)
        }
    }
}

/// A row whose views go on in the next line when there is no room (the
/// kind "flow"): each view as wide as it wants, no wider than the row,
/// the lines as the style "align" says, each view in the middle of its
/// line's height.
struct AlangFlow: Layout {
    var spacing: CGFloat
    var align: HorizontalAlignment
    var rowAlign: VerticalAlignment = .center

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        return AlangFlow.place(subviews.map { size($0, width) }, width, spacing, align, rowAlign).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { size($0, bounds.width) }
        let points = AlangFlow.place(sizes, bounds.width, spacing, align, rowAlign).points
        for (i, s) in subviews.enumerated() {
            s.place(
                at: CGPoint(x: bounds.minX + points[i].x, y: bounds.minY + points[i].y),
                proposal: ProposedViewSize(sizes[i]))
        }
    }

    /// The size a view wants, no wider than the row.
    func size(_ s: LayoutSubview, _ width: CGFloat) -> CGSize {
        let ideal = s.sizeThatFits(.unspecified)
        if ideal.width <= width { return ideal }
        return s.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    /// Where views of these sizes go in lines no wider than width: the
    /// top leading corner of each, and the size of them all, as wide as
    /// the widest line.  rowAlign puts a view at the top, the middle or
    /// the bottom of its line.
    static func place(
        _ sizes: [CGSize], _ width: CGFloat, _ spacing: CGFloat, _ align: HorizontalAlignment,
        _ rowAlign: VerticalAlignment = .center
    ) -> (points: [CGPoint], size: CGSize) {
        var lines: [[Int]] = []
        var x: CGFloat = 0
        for (i, s) in sizes.enumerated() {
            if lines.isEmpty || x + spacing + s.width > width {
                lines.append([i])
                x = s.width
            } else {
                lines[lines.count - 1].append(i)
                x += spacing + s.width
            }
        }
        let widths = lines.map { line in
            line.map { sizes[$0].width }.reduce(0, +) + spacing * CGFloat(line.count - 1)
        }
        let widest = widths.max() ?? 0
        var points = Array(repeating: CGPoint.zero, count: sizes.count)
        var y: CGFloat = 0
        for (k, line) in lines.enumerated() {
            let height = line.map { sizes[$0].height }.max() ?? 0
            let room = (width.isFinite ? max(width, widest) : widest) - widths[k]
            var left: CGFloat = align == .center ? room / 2 : align == .trailing ? room : 0
            for i in line {
                let room = height - sizes[i].height
                points[i] = CGPoint(x: left, y: y + (rowAlign == .top ? 0 : rowAlign == .bottom ? room : room / 2))
                left += sizes[i].width + spacing
            }
            y += height + (k + 1 < lines.count ? spacing : 0)
        }
        return (points, CGSize(width: widest, height: y))
    }
}

extension AlangHost {
    /// The size of the letters that the person chose, in percent of the
    /// usual one (Large): the size of the text of the body in each.
    static func letters(_ type: DynamicTypeSize) -> Double {
        switch type {
        case .xSmall: return 82
        case .small: return 88
        case .medium: return 94
        case .large: return 100
        case .xLarge: return 112
        case .xxLarge: return 124
        case .xxxLarge: return 135
        case .accessibility1: return 165
        case .accessibility2: return 194
        case .accessibility3: return 235
        case .accessibility4: return 276
        case .accessibility5: return 312
        @unknown default: return 100
        }
    }

    /// The screen measured its window, or the person chose letters of
    /// another size: ios_info gives them, and the event "size" says that
    /// one changed.
    static func measured(size: CGSize? = nil, letters type: DynamicTypeSize? = nil) {
        let old = lock.withLock { screen }
        var now = old ?? (0, 0, 100)
        if let size, size.width > 0, size.height > 0 {
            now.0 = Double(size.width)
            now.1 = Double(size.height)
        }
        if let type { now.2 = letters(type) }
        if let old, old == now { return }
        lock.withLock { screen = now }
        if old != nil { Alang.event("size") }
    }
}

// --- the cursor and VoiceOver ---

@_cdecl("ios_set_hint")
public func ios_set_hint(_ v: Int64, _ text: UnsafePointer<CChar>?) {
    AlangHost.view(v)?.hint = AlangHost.string(text)
}

@_cdecl("ios_focus")
public func ios_focus(_ v: Int64) {
    let nav = AlangHost.nav
    nav.focus = v
    nav.focusCount += 1
    if v == 0 {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

@_cdecl("ios_say")
public func ios_say(_ text: UnsafePointer<CChar>?) {
    let s = AlangHost.string(text)
    AlangHost.onMain { UIAccessibility.post(notification: .announcement, argument: s) }
}
