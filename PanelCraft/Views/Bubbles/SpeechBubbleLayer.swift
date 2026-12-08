import SwiftUI

/// Vector annotation layer floating above all panels, so bubbles can cross
/// panel borders. Interactive only in Bubbles mode (so it never steals
/// Pencil strokes while drawing).
struct SpeechBubbleLayer: View {
    let session: EditorSession
    let page: ComicPage
    let isInteractive: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            if isInteractive {
                // Empty-page tap: place a new bubble (or finish editing).
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        SpatialTapGesture(coordinateSpace: .named(PageSpace.name))
                            .onEnded { value in
                                if session.editingBubbleID != nil || session.selectedBubbleID != nil {
                                    session.endBubbleEditing()
                                    session.selectedBubbleID = nil
                                } else {
                                    session.addBubble(at: value.location)
                                }
                            }
                    )
            }

            ForEach(page.bubbles) { bubble in
                BubbleView(session: session,
                           bubble: bubble,
                           isSelected: isInteractive && session.selectedBubbleID == bubble.id,
                           isEditing: isInteractive && session.editingBubbleID == bubble.id)
            }
        }
        .allowsHitTesting(isInteractive)
    }
}

/// SwiftUI `Shape` wrapper around an absolute (page-space) path.
struct AbsolutePathShape: Shape {
    let absolutePath: Path
    init(cgPath: CGPath) { absolutePath = Path(cgPath) }
    func path(in rect: CGRect) -> Path { absolutePath }
}

private struct BubbleView: View {
    let session: EditorSession
    let bubble: SpeechBubble
    let isSelected: Bool
    let isEditing: Bool

    @State private var dragStartFrame: CGRect?

    var body: some View {
        let shape = AbsolutePathShape(cgPath: BubbleGeometry.outlinePath(for: bubble))
        let textRect = BubbleGeometry.textRect(for: bubble)

        ZStack(alignment: .topLeading) {
            shape.fill(Color.white)
            shape.stroke(Color.black, style: StrokeStyle(lineWidth: BubbleGeometry.strokeWidth, lineJoin: .round))

            if isEditing {
                BubbleTextEditor(session: session, bubble: bubble)
                    .frame(width: textRect.width, height: textRect.height)
                    .position(x: textRect.midX, y: textRect.midY)
            } else {
                Text(bubble.displayText)
                    .font(.custom(bubble.fontName, fixedSize: bubble.fontSize))
                    .multilineTextAlignment(bubble.alignment.textAlignment)
                    .foregroundStyle(.black)
                    .frame(width: textRect.width, height: textRect.height, alignment: bubble.alignment.frameAlignment)
                    .position(x: textRect.midX, y: textRect.midY)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(shape)
        .gesture(bodyDrag, including: isEditing ? .subviews : .all)
        .onTapGesture(count: 2) {
            session.selectedBubbleID = bubble.id
            session.editingBubbleID = bubble.id
        }
        .onTapGesture {
            if session.editingBubbleID != bubble.id { session.endBubbleEditing() }
            session.selectedBubbleID = bubble.id
        }
        .overlay {
            if isSelected { BubbleHandles(session: session, bubble: bubble) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(bubble.kind.displayName) bubble: \(bubble.text)")
    }

    private var bodyDrag: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(PageSpace.name))
            .onChanged { value in
                let start = dragStartFrame ?? bubble.frame
                if dragStartFrame == nil {
                    dragStartFrame = start
                    session.selectedBubbleID = bubble.id
                }
                session.updateBubble(bubble.id, save: false) {
                    $0.frame.origin = CGPoint(x: start.minX + value.translation.width,
                                              y: start.minY + value.translation.height)
                }
            }
            .onEnded { _ in
                dragStartFrame = nil
                session.scheduleSave()
            }
    }
}

/// Selection chrome: four corner resize handles and an independent tail-tip handle.
private struct BubbleHandles: View {
    let session: EditorSession
    let bubble: SpeechBubble

    enum Corner: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }

    var body: some View {
        let frame = bubble.frame
        ZStack(alignment: .topLeading) {
            Rectangle()
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)

            ForEach(Corner.allCases, id: \.self) { corner in
                handle(color: .white, border: .accentColor)
                    .position(point(for: corner, in: frame))
                    .gesture(resizeGesture(corner))
            }

            if bubble.showsTail && bubble.kind.supportsTail {
                handle(color: .orange, border: .white)
                    .position(bubble.tailTip)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(PageSpace.name))
                            .onChanged { value in
                                session.updateBubble(bubble.id, save: false) { $0.tailTip = value.location }
                            }
                            .onEnded { _ in session.scheduleSave() }
                    )
                    .accessibilityLabel("Tail tip")
            }
        }
    }

    private func handle(color: Color, border: Color) -> some View {
        Circle()
            .fill(color)
            .overlay(Circle().stroke(border, lineWidth: 2))
            .frame(width: 14, height: 14)
            .shadow(radius: 1)
            .frame(width: 32, height: 32)
            .contentShape(Circle())
    }

    private func point(for corner: Corner, in r: CGRect) -> CGPoint {
        switch corner {
        case .topLeft: CGPoint(x: r.minX, y: r.minY)
        case .topRight: CGPoint(x: r.maxX, y: r.minY)
        case .bottomLeft: CGPoint(x: r.minX, y: r.maxY)
        case .bottomRight: CGPoint(x: r.maxX, y: r.maxY)
        }
    }

    private func resizeGesture(_ corner: Corner) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(PageSpace.name))
            .onChanged { value in
                session.updateBubble(bubble.id, save: false) { b in
                    let r = b.frame
                    let anchor: CGPoint = switch corner {
                    case .topLeft: CGPoint(x: r.maxX, y: r.maxY)
                    case .topRight: CGPoint(x: r.minX, y: r.maxY)
                    case .bottomLeft: CGPoint(x: r.maxX, y: r.minY)
                    case .bottomRight: CGPoint(x: r.minX, y: r.minY)
                    }
                    let p = value.location
                    let minW = SpeechBubble.minimumSize.width, minH = SpeechBubble.minimumSize.height
                    let x0 = p.x < anchor.x ? min(p.x, anchor.x - minW) : anchor.x
                    let x1 = p.x < anchor.x ? anchor.x : max(p.x, anchor.x + minW)
                    let y0 = p.y < anchor.y ? min(p.y, anchor.y - minH) : anchor.y
                    let y1 = p.y < anchor.y ? anchor.y : max(p.y, anchor.y + minH)
                    b.frame = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
                }
            }
            .onEnded { _ in session.scheduleSave() }
    }
}

/// Inline lettering editor shown inside the bubble on double-tap.
private struct BubbleTextEditor: View {
    let session: EditorSession
    let bubble: SpeechBubble
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Type dialogue…", text: Binding(
            get: { bubble.text },
            set: { newValue in session.updateBubble(bubble.id) { $0.text = newValue } }
        ), axis: .vertical)
        .font(.custom(bubble.fontName, fixedSize: bubble.fontSize))
        .multilineTextAlignment(bubble.alignment.textAlignment)
        .textInputAutocapitalization(bubble.isUppercase ? .characters : .sentences)
        .autocorrectionDisabled(false)
        .foregroundStyle(.black)
        .tint(.accentColor)
        .focused($focused)
        .onAppear { focused = true }
        .onChange(of: focused) { _, isFocused in
            if !isFocused, session.editingBubbleID == bubble.id { session.endBubbleEditing() }
        }
    }
}

extension BubbleTextAlignment {
    var textAlignment: TextAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}
