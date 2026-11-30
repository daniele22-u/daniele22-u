import Foundation

/// Sezione modificabile del profilo dell'utente (testo libero, Markdown semplice).
public struct ProfileSection: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var content: String
    public var enabled: Bool

    public init(id: UUID = UUID(), title: String, content: String, enabled: Bool = true) {
        self.id = id
        self.title = title
        self.content = content
        self.enabled = enabled
    }
}

/// Tipo di documento caricato dall'utente.
public enum DocumentKind: String, Codable, Sendable, CaseIterable {
    case cv
    case jobDescription
    case companyInfo
    case preparation

    public var displayName: String {
        switch self {
        case .cv: return "CV"
        case .jobDescription: return "Descrizione posizione"
        case .companyInfo: return "Informazioni azienda"
        case .preparation: return "Preparazione colloquio"
        }
    }

    /// Priorita' nell'allocazione del budget di contesto (piu' basso = piu' importante).
    var priority: Int {
        switch self {
        case .jobDescription: return 0
        case .cv: return 1
        case .companyInfo: return 2
        case .preparation: return 3
        }
    }
}

/// Documento di contesto (testo estratto localmente da PDF/TXT/MD).
public struct ContextDocument: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: DocumentKind
    public var name: String
    public var text: String
    public var enabled: Bool
    public var importedAt: Date

    public init(id: UUID = UUID(), kind: DocumentKind, name: String, text: String, enabled: Bool = true, importedAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.name = name
        self.text = text
        self.enabled = enabled
        self.importedAt = importedAt
    }
}

/// Contesto del colloquio specifico (azienda, ruolo, note libere).
public struct JobContext: Codable, Equatable, Sendable {
    public var company: String
    public var role: String
    public var notes: String

    public init(company: String = "", role: String = "", notes: String = "") {
        self.company = company
        self.role = role
        self.notes = notes
    }

    public var isEmpty: Bool {
        company.trimmed.isEmpty && role.trimmed.isEmpty && notes.trimmed.isEmpty
    }
}

/// Knowledge base personale dell'utente. Tutto e' modificabile dall'interfaccia.
public struct KnowledgeBase: Codable, Equatable, Sendable {
    public var candidateName: String
    public var sections: [ProfileSection]
    public var documents: [ContextDocument]
    public var job: JobContext

    public init(candidateName: String = "", sections: [ProfileSection], documents: [ContextDocument] = [], job: JobContext = JobContext()) {
        self.candidateName = candidateName
        self.sections = sections
        self.documents = documents
        self.job = job
    }

    /// Profilo iniziale fornito dall'utente nella specifica del progetto.
    /// Contiene solo informazioni dichiarate: nessun dato inventato.
    public static let initial = KnowledgeBase(
        candidateName: "",
        sections: [
            ProfileSection(title: "Formazione", content: """
            - Laurea triennale in Biomedical Engineering, Università degli Studi di Cagliari.
            - Laurea magistrale in Biomedical Engineering, Politecnico di Milano. Votazione: 110/110.
            """),
            ProfileSection(title: "Specializzazione", content: """
            Biomedical Engineering, Neural Engineering, Brain-Computer Interfaces, EEG Signal Processing, Deep Learning, Neural Signal Decoding.
            """),
            ProfileSection(title: "Tesi magistrale", content: """
            Titolo: "HyperSTNet: A Space-Time Hypergraph Network for Imagined Speech Decoding from EEG".
            Progetto di deep learning per la decodifica dell'immaginazione del linguaggio (imagined speech) a partire da segnali EEG.
            Competenze e metodologie: Python e PyTorch; Graph Neural Networks; Hypergraph Neural Networks; Graph Convolutional Networks; Graph Attention Networks; Domain Adversarial Neural Networks; Functional Connectivity; Phase Locking Value (PLV); Weighted Phase Lag Index (wPLI); Riemannian Geometry; Cross-subject learning; Signal preprocessing; EEG feature extraction.
            Risultati: risultati competitivi rispetto ai benchmark pubblici di riferimento, con un'architettura significativamente più leggera. (Valori numerici esatti non indicati nel profilo.)
            """),
            ProfileSection(title: "Altri progetti", content: """
            - ICU mortality prediction tramite serie temporali.
            - Sleep EEG analysis.
            - MRI lesion analysis.
            - Sleep ECG and respiratory signal analysis.
            - Brain tumor segmentation.
            """),
            ProfileSection(title: "Esperienza internazionale", content: """
            Erasmus presso Lodz University of Technology (Polonia) nel 2024, con attività di ricerca per la tesi triennale.
            """),
            ProfileSection(title: "Competenze informatiche", content: """
            Python: Advanced. PyTorch: Advanced. Deep Learning: Advanced. MATLAB: Advanced. Signal Processing: Advanced. SQL: Intermediate. C/C++: Intermediate.
            """),
            ProfileSection(title: "Lingue", content: """
            Italiano: madrelingua. Inglese: fluente. Spagnolo: base.
            """)
        ]
    )
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
