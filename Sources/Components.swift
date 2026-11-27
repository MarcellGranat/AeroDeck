import AppKit
import SwiftUI

struct WorkspaceIcon: View {
    let symbol: String
    var size: CGFloat = 28
    var highlighted = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .medium))
            .frame(width: size, height: size)
            .foregroundStyle(highlighted ? Color.white : Color.accentColor)
            .background(
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(highlighted ? Color.white.opacity(0.2) : Color.accentColor.opacity(0.14))
            )
    }
}

struct WorkspaceBadge: View {
    let name: String
    var focused = false
    var inverted = false
    var dynamic = false

    var body: some View {
        if !name.isEmpty || dynamic {
            Text(name.isEmpty ? "auto" : (dynamic ? "→" + name : name))
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 18)
                .foregroundStyle(inverted ? Color.accentColor : (focused ? Color.white : Color.secondary))
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(inverted ? Color.white : (focused ? Color.accentColor : Color.primary.opacity(0.08)))
                )
                .help(dynamic
                      ? (name.isEmpty ? "Opens on the first empty AeroSpace workspace" : "Last opened on AeroSpace workspace \(name)")
                      : (focused ? "AeroSpace workspace \(name) (focused)" : "AeroSpace workspace \(name)"))
        }
    }
}

/// Plain-text editor for bash: monospaced, no smart quotes / dashes / autocorrect.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        guard let tv = scroll.documentView as? NSTextView else { return scroll }
        tv.delegate = context.coordinator
        tv.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 6, height: 8)
        tv.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? NSTextView else { return }
        if tv.string != text {
            let sel = tv.selectedRanges
            tv.string = text
            let len = (text as NSString).length
            let kept = sel.filter { $0.rangeValue.upperBound <= len }
            tv.selectedRanges = kept.isEmpty ? [NSValue(range: NSRange(location: len, length: 0))] : kept
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditor
        init(_ parent: CodeEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }
    }
}

/// Auto-scrolling, selectable log output.
struct LogView: View {
    let text: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(text.isEmpty ? "No output yet. Launch the workspace to see what your script prints." : text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(text.isEmpty ? Color.secondary : Color.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                Color.clear.frame(height: 1).id("bottom")
            }
            .onChange(of: text) { _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }
}
