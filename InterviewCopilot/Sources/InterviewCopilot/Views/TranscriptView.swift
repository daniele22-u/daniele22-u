import CopilotCore
import SwiftUI

/// Trascrizione della conversazione con distinzione intervistatore/utente
/// ed evidenziazione delle domande riconosciute.
struct TranscriptView: View {
    @EnvironmentObject private var controller: SessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Trascrizione").font(.subheadline.weight(.semibold))
                Spacer()
                Text(sttLabel).font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if controller.segments.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.bubble").font(.largeTitle).foregroundStyle(.tertiary)
                    Text(controller.listeningState == .listening ? "In ascolto… la conversazione apparirà qui." : "Premi Start Listening per iniziare.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(controller.segments) { segment in
                                SegmentRow(segment: segment).id(segment.id)
                            }
                        }
                        .padding(10)
                    }
                    .onChange(of: controller.segments.last?.text) { _ in
                        if let last = controller.segments.last?.id {
                            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(last, anchor: .bottom) }
                        }
                    }
                }
            }
        }
    }

    private var sttLabel: String {
        controller.settings.sttProvider == .appleOnDevice ? "Apple on-device" : "Deepgram cloud"
    }
}

struct SegmentRow: View {
    let segment: TranscriptSegment

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(segment.speaker.displayName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(segment.speaker == .interviewer ? Theme.interviewer : Theme.user)
                if segment.isQuestion {
                    Label("Domanda", systemImage: "questionmark.bubble.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.keyword)
                        .labelStyle(.titleAndIcon)
                }
                Spacer()
                if let c = segment.confidence {
                    Text("\(Int((c * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(c < 0.6 ? Color.orange : Color.secondary)
                        .help("Confidenza della trascrizione")
                }
                if segment.language != .unknown {
                    Text(segment.language.shortCode).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Text(segment.text)
                .font(.callout)
                .italic(!segment.isFinal)
                .foregroundStyle(segment.isFinal ? Color.primary : Color.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(segment.isQuestion ? Theme.questionHighlight : Theme.card.opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(segment.isQuestion ? Theme.keyword.opacity(0.6) : Color.clear, lineWidth: 1)
        )
    }
}
