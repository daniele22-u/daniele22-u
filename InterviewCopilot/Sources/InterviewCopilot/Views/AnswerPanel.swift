import CopilotCore
import SwiftUI

/// Pannello della risposta AI: e' l'elemento visivamente predominante.
struct AnswerPanel: View {
    @EnvironmentObject private var controller: SessionController
    let compact: Bool
    @State private var showHistory = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let entry = controller.displayedEntry {
                        AnswerCard(entry: entry, compact: compact, fontSize: controller.settings.answerFontSize)
                    } else {
                        EmptyAnswerView()
                    }
                    if let note = controller.lastSkipNote {
                        Label(note, systemImage: "text.bubble")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(compact ? 12 : 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !compact && !controller.history.isEmpty {
                Divider()
                HistoryStrip(expanded: $showHistory)
            }
        }
    }
}

struct EmptyAnswerView: View {
    @EnvironmentObject private var controller: SessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("In attesa di una domanda")
                .font(.title3.weight(.semibold))
            Text("Quando l'intervistatore fa una domanda e si ferma, la risposta suggerita apparirà qui in pochi secondi. I commenti e le battute informali vengono ignorati.")
                .foregroundStyle(.secondary)
            if case .notConfigured(let message) = controller.aiStatus {
                Label(message + ". Apri Impostazioni > AI.", systemImage: "key.slash")
                    .foregroundStyle(.orange)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))
    }
}

struct AnswerCard: View {
    @EnvironmentObject private var controller: SessionController
    let entry: QAEntry
    let compact: Bool
    let fontSize: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Domanda identificata
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Domanda").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    if let category = entry.category {
                        Badge(text: category.displayName, color: .blue)
                    }
                    if entry.trigger == .ambiguous {
                        Badge(text: "Domanda incerta", color: .orange)
                            .help("La battuta non era chiaramente una domanda: verifica che sia completa.")
                    }
                    if entry.trigger == .contextUpdate {
                        Badge(text: "Aggiornata con nuovo contesto", color: .purple)
                    }
                    if entry.style == .shorter { Badge(text: "Più breve", color: .gray) }
                    if entry.style == .moreTechnical { Badge(text: "Più tecnica", color: .gray) }
                    Spacer()
                    Text(entry.language.shortCode).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                Text(entry.question)
                    .font(compact ? .callout : .body)
                    .foregroundStyle(.secondary)
                    .lineLimit(compact ? 2 : 5)
                    .textSelection(.enabled)
            }

            Divider()

            // Risposta suggerita
            switch entry.status {
            case .failed:
                Label(entry.errorMessage ?? "Errore nella generazione.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            case .skipped:
                Text("Il modello ha classificato la battuta come non interrogativa: nessuna risposta.")
                    .foregroundStyle(.secondary)
            default:
                if entry.answer.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Sto preparando la risposta…").foregroundStyle(.secondary)
                    }
                } else {
                    Text(Self.highlighted(entry.answer))
                        .font(.system(size: fontSize, weight: .regular))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .animation(.easeOut(duration: 0.1), value: entry.answer)
                }
            }

            if entry.grounding == .ungrounded || entry.grounding == .partial {
                Label(entry.grounding == .ungrounded
                      ? "Il profilo non contiene informazioni su questo: risposta prudente, adattala a ciò che hai fatto davvero."
                      : "Risposta basata solo in parte sul profilo: verifica i dettagli prima di dirli.",
                      systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            // Metriche e azioni
            HStack(spacing: 10) {
                if let first = entry.firstTokenLatency {
                    Label(String(format: "%.1f s", first), systemImage: "bolt.fill")
                        .help("Tempo dalla fine della domanda alla prima parola")
                }
                if let total = entry.totalLatency {
                    Label(String(format: "%.1f s", total), systemImage: "clock")
                        .help("Tempo totale di generazione")
                }
                if !compact {
                    Text(entry.providerDescription).lineLimit(1)
                }
                Spacer()
                Button { controller.copyAnswer() } label: { Label("Copia", systemImage: "doc.on.doc") }
                    .disabled(entry.answer.isEmpty)
                Button { controller.regenerate(style: .standard) } label: { Label("Rigenera", systemImage: "arrow.clockwise") }
                Button { controller.regenerate(style: .shorter) } label: { Label("Più breve", systemImage: "text.badge.minus") }
                Button { controller.regenerate(style: .moreTechnical) } label: { Label("Più tecnica", systemImage: "cpu") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .labelStyle(compact ? AnyLabelStyle(IconOnlyLabelStyle()) : AnyLabelStyle(TitleAndIconLabelStyle()))
            .disabled(entry.status == .generating)
        }
        .padding(compact ? 14 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(entry.status == .generating ? Theme.accent.opacity(0.6) : Color.clear, lineWidth: 1.5))
    }

    /// Converte il **grassetto** del modello in parole chiave evidenziate.
    static func highlighted(_ markdown: String) -> AttributedString {
        var attributed = (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(markdown)
        let keywordRanges = attributed.runs
            .filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }
            .map(\.range)
        for range in keywordRanges {
            attributed[range].foregroundColor = Theme.keyword
        }
        return attributed
    }
}

/// Type-erasure minimale per alternare stili di Label.
struct AnyLabelStyle: LabelStyle {
    private let make: (LabelStyleConfiguration) -> AnyView
    init<S: LabelStyle>(_ style: S) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }
    func makeBody(configuration: LabelStyleConfiguration) -> some View { make(configuration) }
}

struct Badge: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}

/// Cronologia delle domande e risposte della sessione.
struct HistoryStrip: View {
    @EnvironmentObject private var controller: SessionController
    @Binding var expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    expanded.toggle()
                } label: {
                    HStack {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        Text("Cronologia (\(answered.count))").font(.caption.weight(.semibold))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                if controller.selectedEntryID != nil {
                    Button("Torna all'ultima") { controller.selectedEntryID = nil }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)

            if expanded {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(answered.reversed()) { entry in
                            Button {
                                controller.selectedEntryID = entry.id
                            } label: {
                                HStack {
                                    Text(entry.question).lineLimit(1)
                                    Spacer()
                                    if let c = entry.category { Text(c.displayName).foregroundStyle(.secondary) }
                                }
                                .font(.caption)
                                .padding(.vertical, 4)
                                .padding(.horizontal, 8)
                                .background(RoundedRectangle(cornerRadius: 6).fill(controller.selectedEntryID == entry.id ? Theme.accent.opacity(0.2) : Color.clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                }
                .frame(maxHeight: 150)
            }
        }
    }

    private var answered: [QAEntry] {
        controller.history.filter { $0.status == .completed || $0.status == .failed || $0.status == .generating }
    }
}
