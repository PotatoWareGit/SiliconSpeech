import SwiftUI

struct PillView: View {
    @Environment(DictationController.self) private var dictation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glass
    /// Waits a moment after the shortcut, so ⌃⌥ shortcuts of other apps don't flash the pill.
    @State private var isShown = false

    private var showsText: Bool { dictation.phase.isCapturing && !dictation.liveText.isEmpty }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 10) {
                if isShown && showsText {
                    LiveText(text: dictation.liveText)
                        .glassEffect(.regular, in: .rect(cornerRadius: 22))
                        .glassEffectID("text", in: glass)
                }
                // Gone as soon as the phase is idle, so it fades out with its last content.
                if isShown && dictation.phase != .idle {
                    content
                        .frame(height: 48)
                        .glassEffect(.regular.interactive(), in: .capsule)
                        .glassEffectID("pill", in: glass)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 14)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .bouncy(duration: 0.35), value: dictation.phase)
        .animation(.smooth(duration: 0.3), value: dictation.isLoadingModel)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.3), value: showsText)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .bouncy(duration: 0.35), value: isShown)
        .task(id: dictation.phase == .idle) {
            if dictation.phase != .idle {
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled else { return }
            }
            isShown = dictation.phase != .idle
        }
    }

    @ViewBuilder private var content: some View {
        switch dictation.phase {
        case .idle, .starting:
            ProgressView().controlSize(.small).padding(.horizontal, 24)
        case let .recording(since):
            HStack(spacing: 12) {
                PillButton(symbol: "xmark", label: "Cancel") { dictation.cancel() }
                Waveform(levels: dictation.levels)
                Text(since, style: .timer)
                    .font(.system(.callout, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 36, alignment: .trailing)
                PillButton(symbol: "checkmark", label: "Finish", isProminent: true) { dictation.stop() }
            }
            .padding(.horizontal, 9)
        case .transcribing:
            if dictation.isLoadingModel {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading model…").font(.callout.weight(.medium))
                }
                .padding(.horizontal, 20)
            } else {
                ThinkingWave().padding(.horizontal, 24)
            }
        case .inserted:
            Image(systemName: "checkmark")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.green)
                .padding(.horizontal, 24)
                .accessibilityLabel("Text inserted")
        case .copied:
            Label("Copied. Press ⌘V to paste.", systemImage: "doc.on.clipboard")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 20)
        case .nothingHeard:
            Label("Nothing heard", systemImage: "waveform.slash")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 20)
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.callout.weight(.medium))
                .symbolRenderingMode(.multicolor)
                .lineLimit(1)
                .padding(.horizontal, 20)
        }
    }
}

private struct PillButton: View {
    let symbol: String
    let label: LocalizedStringKey
    var isProminent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(isProminent ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(width: 30, height: 30)
                .background(isProminent ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Recent loudness as bars, newest on the right.
private struct Waveform: View {
    let levels: [Double]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(.primary)
                    .frame(width: 3, height: 4 + 24 * levels[index])
                    // The oldest bars fade out instead of ending abruptly.
                    .opacity(min(1, 0.25 + Double(index) / 10))
            }
        }
        .frame(height: 30)
        .animation(.linear(duration: 0.05), value: levels)
        .accessibilityHidden(true)
    }
}

/// A calm travelling wave for the moment between the last word and the finished text.
private struct ThinkingWave: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0 ..< 7, id: \.self) { index in
                    Capsule()
                        .fill(.primary)
                        .frame(width: 4, height: 7 + 11 * pow(sin(time * 4.5 - Double(index) * 0.55), 2))
                }
            }
            .frame(height: 24)
        }
        .accessibilityLabel("Transcribing")
    }
}

/// The last lines of the text so far.
private struct LiveText: View {
    let text: String

    var body: some View {
        // The hidden copy is at most three lines high. The visible one is as long as it needs
        // to be and sits on the same last line, so older lines scroll out at the top.
        Text(text)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hidden()
            .overlay(alignment: .bottomLeading) {
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            .clipped()
            .font(.body)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: 500)
            .fixedSize(horizontal: false, vertical: true)
    }
}
