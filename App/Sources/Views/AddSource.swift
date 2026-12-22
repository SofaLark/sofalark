import SofalarkCore
import SwiftUI
import UniformTypeIdentifiers

struct Welcome: View {
    @State private var add = false
    @EnvironmentObject var model: AppModel
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image("SofaBird").resizable().scaledToFit().frame(width: 230).padding(.top, 56).accessibilityHidden(true)
                Text("Sofalark").font(.system(size: 44, weight: .heavy, design: .rounded)).foregroundStyle(Color.lark)
                Text("A player for the channels and videos you already have. Add your playlist or your media service and settle in.")
                    .multilineTextAlignment(.center)
                VStack(spacing: 12) {
                    Button("Add your source") { add = true }.buttonStyle(LarkButton())
                    Button("Try it with free films") { Task { try? await model.add(Source(name: "Free films", place: .demo)) } }.buttonStyle(LarkButton(strong: false))
                }
                .padding(.top, 14)
                Text("Sofalark comes with no channels or subscriptions. Only add sources you have the right to watch.")
                    .font(.footnote).foregroundStyle(Color.quiet).multilineTextAlignment(.center).padding(.top, 8)
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
        .nightBackground()
        .sheet(isPresented: $add) { AddSource() }
    }
}

struct AddSource: View {
    enum Way: String, CaseIterable { case login = "Login", web = "Playlist link", file = "File" }
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var way = Way.login
    @State private var name = ""
    @State private var server = ""
    @State private var user = ""
    @State private var password = ""
    @State private var link = ""
    @State private var file: URL?
    @State private var picking = false
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind of source", selection: $way) { ForEach(Way.allCases, id: \.self) { Text($0.rawValue) } }
                        .pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                Section {
                    switch way {
                    case .login:
                        field("Server address", $server).keyboardType(.URL).textContentType(.URL)
                        field("Username", $user).textContentType(.username)
                        SecureField("Password", text: $password).textContentType(.password)
                    case .web: field("Link to an M3U playlist", $link).keyboardType(.URL).textContentType(.URL)
                    case .file: Button(file?.lastPathComponent ?? "Choose an M3U file") { picking = true }
                    }
                    TextField("Name in the app (optional)", text: $name)
                } footer: {
                    switch way {
                    case .login: Text("For media services that gave you a server address, a username and a password (Xtream Codes compatible). Your password stays on this iPhone.")
                    case .web: Text("The link often ends in .m3u or .m3u8.")
                    case .file: Text("Sofalark keeps its own copy. Add the file again when it changes.")
                    }
                }
                if let p = problem { Section { Text(p).foregroundStyle(Color.beak) } }
                Section {
                    Button { save() } label: {
                        HStack { Spacer(); if busy { ProgressView() } else { Text("Add source").fontWeight(.semibold) }; Spacer() }
                    }
                    .disabled(busy || !ready)
                } footer: { Text("Only add sources you have the right to watch.") }
            }
            .scrollContentBackground(.hidden).nightBackground()
            .navigationTitle("Add a source").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "m3u"), UTType(filenameExtension: "m3u8"), .plainText, .data].compactMap { $0 }) { r in
                if case .success(let u) = r { file = u; problem = nil }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    private func field(_ name: String, _ text: Binding<String>) -> some View {
        TextField(name, text: text).textInputAutocapitalization(.never).autocorrectionDisabled()
    }
    private var ready: Bool {
        switch way {
        case .login: return !server.isEmpty && !user.isEmpty && !password.isEmpty
        case .web: return !link.trimmingCharacters(in: .whitespaces).isEmpty
        case .file: return file != nil
        }
    }

    private func save() {
        problem = nil
        busy = true
        Task {
            do {
                let (s, p) = try make()
                try await model.add(s, password: p)
                dismiss()
            } catch { problem = (error as? SourceError)?.message ?? error.localizedDescription }
            busy = false
        }
    }

    private func make() throws -> (Source, String?) {
        func named(_ other: String) -> String { let n = name.trimmingCharacters(in: .whitespaces); return n.isEmpty ? other : n }
        switch way {
        case .login:
            // People often paste the whole playlist link into the server field.
            guard let base = Login.base(server) else { throw SourceError.badAddress }
            return (Source(name: named(URL(string: base)?.host ?? "My service"), place: .login(server: base, user: user.trimmingCharacters(in: .whitespaces))), password)
        case .web:
            let a = link.trimmingCharacters(in: .whitespacesAndNewlines)
            if let l = Login.inPlaylist(a) { // the same service, better: with posters, details and a guide
                return (Source(name: named(URL(string: l.server)?.host ?? "My service"), place: .login(server: l.server, user: l.user)), l.password)
            }
            guard let u = URL(string: a), let h = u.host, u.scheme == "http" || u.scheme == "https" else { throw SourceError.badAddress }
            return (Source(name: named(h), place: .playlist(address: a)), nil)
        case .file:
            guard let f = file else { throw SourceError.notAPlaylist }
            let open = f.startAccessingSecurityScopedResource()
            defer { if open { f.stopAccessingSecurityScopedResource() } }
            let own = UUID().uuidString + ".m3u"
            try Data(contentsOf: f).write(to: Disk.support.appendingPathComponent(own), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return (Source(name: named(f.deletingPathExtension().lastPathComponent), place: .file(name: own)), nil)
        }
    }
}
