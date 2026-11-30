import SwiftUI
import UniformTypeIdentifiers

/// Finds subtitles online through the server's subtitle providers (such as
/// Jellyfin's OpenSubtitles plugin) and adds the chosen one to the title.
public struct SubtitleSearchView: View {
    let controller: PlayerController
    @Environment(\.dismiss) private var dismiss
    @State private var language: String
    @State private var results: [RemoteSubtitle] = []
    @State private var searching = false
    @State private var adding: String?
    @State private var message: String?
    // Adding a file
    @State private var importing = false
    @State private var picked: (name: String, data: Data)?
    @State private var forced = false
    @State private var hearingImpaired = false
    @State private var upload = true
    @State private var fileNote: String?
    @State private var savingFile = false

    public init(controller: PlayerController) {
        self.controller = controller
        let preferred = PlaybackSettings.shared.preferredSubtitleLanguage
        let device = Locale.current.language.languageCode?.identifier
        let match = Self.languages.first { Languages.same($0.code, preferred) }
            ?? Self.languages.first { Languages.same($0.code, device) }
        _language = State(initialValue: match?.code ?? "eng")
    }

    /// Jellyfin's three-letter codes for the languages providers cover best.
    static let languages: [(code: String, name: String)] = [
        "eng", "spa", "fre", "ger", "ita", "por", "dut", "swe", "nor", "dan", "fin", "pol", "cze", "hun",
        "rum", "gre", "tur", "rus", "ukr", "ara", "heb", "hin", "jpn", "kor", "chi", "vie", "tha", "ind",
    ].map { ($0, Locale.current.localizedString(forLanguageCode: Languages.normalise($0) ?? $0) ?? $0) }
        .sorted { $0.1 < $1.1 }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Language", selection: $language) {
                        ForEach(Self.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                } footer: {
                    if controller.canSearchSubtitles {
                        Text("Searches the subtitle providers set up on your Jellyfin server, such as the OpenSubtitles plugin. The subtitle is saved on the server for everyone.")
                    }
                }

                fileSection

                if controller.canSearchSubtitles {
                Section("Online") {
                    if searching {
                        HStack { Spacer(); ProgressView(); Spacer() }
                    } else if let message {
                        Text(message).foregroundStyle(.secondary)
                    } else {
                        ForEach(results) { r in row(r) }
                    }
                }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: Self.fileTypes) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    picked = (url.lastPathComponent, data)
                    fileNote = nil
                }
            }
            .navigationTitle("Add Subtitles")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .task(id: language) { if controller.canSearchSubtitles { await search() } }
        }
        #if os(macOS)
        .frame(width: 480, height: 520)
        #endif
    }

    static let fileTypes: [UTType] = ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) }

    @ViewBuilder
    private var fileSection: some View {
        Section {
            if let picked {
                LabeledContent("File", value: picked.name)
                Toggle("Forced (foreign parts only)", isOn: $forced)
                Toggle("For the deaf and hard of hearing", isOn: $hearingImpaired)
                Toggle("Upload to Server", isOn: $upload)
                Button {
                    Task { await addFile(picked) }
                } label: {
                    HStack {
                        Text("Add Subtitle")
                        if savingFile { Spacer(); ProgressView().controlSize(.small) }
                    }
                }
                .disabled(savingFile)
            } else {
                Button { importing = true } label: { Label("Choose a Subtitle File\u{2026}", systemImage: "doc.badge.plus") }
            }
            if let fileNote { Text(fileNote).font(.callout).foregroundStyle(.secondary) }
        } header: {
            Text("From a File")
        } footer: {
            Text("SRT or WebVTT. It plays straight away, is kept with the download if you've downloaded this title, and can be uploaded so it's on your server for every device. Uploads made offline are sent when you're next online.")
        }
    }

    private func addFile(_ file: (name: String, data: Data)) async {
        savingFile = true
        defer { savingFile = false }
        do {
            let note = try await controller.addSubtitleFile(file.data, fileName: file.name, language: language, isForced: forced,
                                                            isHearingImpaired: hearingImpaired, upload: upload)
            picked = nil
            if let note { fileNote = "Added. " + note } else { dismiss() }
        } catch {
            fileNote = error.localizedDescription
        }
    }

    private func row(_ r: RemoteSubtitle) -> some View {
        Button {
            Task { await add(r) }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.name ?? r.id).lineLimit(2)
                    HStack(spacing: 6) {
                        Text([r.providerName, r.format?.uppercased()].compactMap { $0 }.joined(separator: " · "))
                        if r.isHashMatch == true { tag("Exact match") }
                        if r.hearingImpaired == true { tag("SDH") }
                        if r.machineTranslated == true || r.aiTranslated == true { tag("Machine translated") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if adding == r.id {
                    ProgressView().controlSize(.small)
                } else if let n = r.downloadCount, n > 0 {
                    Label(n.formatted(.number.notation(.compactName)), systemImage: "arrow.down.circle")
                        .font(.caption).foregroundStyle(.secondary).labelStyle(.titleAndIcon)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(adding != nil)
    }

    private func tag(_ s: String) -> some View {
        Text(s).font(.caption2.weight(.semibold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(.secondary.opacity(0.15), in: Capsule())
    }

    private func search() async {
        searching = true
        message = nil
        do {
            results = try await controller.searchSubtitles(language: language)
            if results.isEmpty {
                message = "No subtitles found. If this keeps happening, check a subtitle provider such as OpenSubtitles is installed and set up on your server."
            }
        } catch JellyfinError.http(let code) where code == 403 {
            results = []
            message = "Your Jellyfin account isn't allowed to manage subtitles. An administrator can turn on \u{201C}Allow subtitle management\u{201D} for you."
        } catch {
            results = []
            message = "Couldn't search: \(error.localizedDescription)"
        }
        searching = false
    }

    private func add(_ r: RemoteSubtitle) async {
        adding = r.id
        do {
            try await controller.addOnlineSubtitle(r)
            adding = nil
            dismiss()
        } catch {
            adding = nil
            message = "Couldn't add the subtitle: \(error.localizedDescription)"
        }
    }
}
