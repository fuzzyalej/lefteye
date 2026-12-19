import AppKit

struct EmptyBlock {
    let decoration: ParagraphDecoration
    let lineHeight: CGFloat

    var height: CGFloat { decoration.topMargin + lineHeight + decoration.bottomMargin }

    func draw(in frame: CGRect, _ context: CGContext) {
        let canvas = Canvas(context: context, origin: frame.origin, columnWidth: frame.width, height: frame.height)
        for ornament in decoration.background + decoration.foreground { ornament.draw(on: canvas) }
    }
}
