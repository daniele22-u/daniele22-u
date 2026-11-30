import CopilotCore
import SwiftUI
import UniformTypeIdentifiers

/// Knowledge base personale: profilo, posizione/azienda, documenti (CV, job description, preparazione).
struct KnowledgeBaseView: View {
    @EnvironmentObject private var controller: SessionController
    @State private var importKind: DocumentKind = .cv
    @State private var showImporter = false
    @State private var importMessage: String?
    @State private var confirmReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Queste informazioni sono l'unica fonte usata per descrivere te e le tue esperienze. Il modello ha l'istruzione di non inventare nulla che non sia scritto qui.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                GroupBox("Candidato") {
                    TextField("Nome (facoltativo)", text: $controller.knowledgeBase.candidateName)
                        .textFieldStyle(.roundedBorder)
                        .padding(6)
                }

                GroupBox("Posizione e azienda") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Azienda", text: $controller.knowledgeBase.job.company)
                        TextField("Ruolo / posizione", text: $controller.knowledgeBase.job.role)
                        Text("Note (cosa sai dell'azienda, del team, del colloquio)").font(.caption).foregroundStyle(.secondary)
                        TextEditor(text: $controller.knowledgeBase.job.notes)
                            .frame(minHeight: 60)
                            .font(.callout)
                    }
                    .textFieldStyle(.roundedBorder)
                    .padding(6)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach($controller.knowledgeBase.sections) { $section in
                            SectionEditor(section: $section) {
                                controller.knowledgeBase.sections.removeAll { $0.id == section.id }
                            }
                        }
                        HStack {
                            Button {
                                controller.knowledgeBase.sections.append(ProfileSection(title: "Nuova sezione", content: ""))
                            } label: { Label("Aggiungi sezione", systemImage: "plus") }
                            Spacer()
                            Button("Ripristina profilo iniziale", role: .destructive) { confirmReset = true }
                        }
                    }
                    .padding(6)
                } label: {
                    Text("Profilo")
                }

                GroupBox("Documenti") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Picker("Tipo", selection: $importKind) {
                                ForEach(DocumentKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
                            }
                            .frame(maxWidth: 280)
                            Button { showImporter = true } label: { Label("Carica PDF / TXT / MD…", systemImage: "doc.badge.plus") }
                        }
                        if let importMessage {
                            Text(importMessage).font(.caption).foregroundStyle(.secondary)
                        }
                        if controller.knowledgeBase.documents.isEmpty {
                            Text("Nessun documento. Carica il CV in PDF e la descrizione della posizione per risposte più mirate.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        ForEach($controller.knowledgeBase.documents) { $doc in
                            DocumentRow(document: $doc) {
                                controller.knowledgeBase.documents.removeAll { $0.id == doc.id }
                            }
                        }
                        Text("Il testo viene estratto localmente. Viene inviato al provider AI configurato come contesto delle risposte (circa i primi 14.000 caratteri complessivi).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(6)
                }
            }
            .padding(20)
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.allowedTypes, allowsMultipleSelection: true) { result in
            handleImport(result)
        }
        .confirmationDialog("Ripristinare il profilo iniziale? Le sezioni modificate andranno perse (i documenti restano).", isPresented: $confirmReset) {
            Button("Ripristina", role: .destructive) {
                controller.knowledgeBase.sections = KnowledgeBase.initial.sections
            }
        }
    }

    static var allowedTypes: [UTType] {
        var types: [UTType] = [.pdf, .plainText, .text]
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        return types
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importMessage = error.localizedDescription
        case .success(let urls):
            var imported: [String] = []
            var errors: [String] = []
            for url in urls {
                do {
                    let doc = try DocumentImporter.importDocument(at: url, kind: importKind)
                    controller.knowledgeBase.documents.append(doc)
                    imported.append("\(doc.name) (\(doc.text.count) caratteri)")
                } catch {
                    errors.append(error.localizedDescription)
                }
            }
            var lines = errors
            if !imported.isEmpty { lines.insert("Importati: " + imported.joined(separator: ", "), at: 0) }
            importMessage = lines.joined(separator: "\n")
        }
    }
}

struct SectionEditor: View {
    @Binding var section: ProfileSection
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField("Titolo", text: $section.title)
                    .textFieldStyle(.roundedBorder)
                    .font(.headline)
                Toggle("Usa", isOn: $section.enabled)
                    .toggleStyle(.checkbox)
                    .help("Se disattivata, la sezione non viene inviata al modello")
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
            }
            TextEditor(text: $section.content)
                .font(.callout)
                .frame(minHeight: 70)
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.card))
        }
        .opacity(section.enabled ? 1 : 0.5)
    }
}

struct DocumentRow: View {
    @Binding var document: ContextDocument
    let onDelete: () -> Void
    @State private var showPreview = false

    var body: some View {
        HStack {
            Toggle("", isOn: $document.enabled).toggleStyle(.checkbox).labelsHidden()
            Image(systemName: "doc.text")
            VStack(alignment: .leading) {
                Text(document.name).lineLimit(1)
                Text("\(document.kind.displayName) · \(document.text.count) caratteri").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Anteprima") { showPreview = true }
                .buttonStyle(.borderless)
            Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
        }
        .popover(isPresented: $showPreview) {
            ScrollView {
                Text(document.text).font(.caption).textSelection(.enabled).padding()
            }
            .frame(width: 480, height: 360)
        }
    }
}
