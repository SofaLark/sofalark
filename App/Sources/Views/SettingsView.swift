import SofalarkCore
import SwiftUI

enum Links {
    // The website of the business behind the app: both pages must be online before the app goes to Apple.
    static let privacy = URL(string: "https://sofalark.com/privacy")!
    static let support = URL(string: "https://sofalark.com/support")!
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var pro: Pro
    @Environment(\.dismiss) private var dismiss
    @State private var add = false
    @State private var offer = false
    @State private var lock = false

    var body: some View {
        NavigationStack {
            List {
                SwiftUI.Group {
                Section("Sources") {
                    ForEach(model.sources) { s in
                        NavigationLink { SourceView(source: s) } label: {
                            HStack { Text(s.name); Spacer(); if s.id == model.current?.id { Text("In use").font(.footnote).foregroundStyle(Color.quiet) } }
                        }
                    }
                    Button { if pro.owned || model.sources.allSatisfy({ $0.place == .demo }) { add = true } else { offer = true } } label: { Label("Add a source", systemImage: "plus") }
                }
                Section {
                    if pro.bought {
                        NavigationLink { DevicesView() } label: {
                            Label(pro.owned ? "Pro, on \(pro.devices.count) of \(Seats.limit) devices" : "Pro isn't on for this device", systemImage: pro.owned ? "heart.fill" : "exclamationmark.triangle.fill")
                        }
                    }
                    else { Button { offer = true } label: { Label("Get Sofalark Pro", systemImage: "sparkles") } }
                }
                Section {
                    Button { if pro.owned || model.hasLocks { lock = true } else { offer = true } } label: { Label("Lock groups with a code", systemImage: "lock.fill") }
                    if model.hasLocks { UnlockRow() }
                } footer: { Text("Locked groups disappear from lists, search and Home until the code is typed in.") }
                Section {
                    Link("Help and contact", destination: Links.support)
                    Link("Privacy", destination: Links.privacy)
                    Link("Terms of use", destination: Links.terms)
                    NavigationLink("About") { AboutView() }
                }
                }
                .listRowBackground(Color.panel)
            }
            .scrollContentBackground(.hidden).nightBackground()
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $add) { AddSource() }
            .sheet(isPresented: $offer) { ProView() }
            .sheet(isPresented: $lock) { LockView() }
        }
    }
}

struct SourceView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let source: Source
    @State private var name = ""
    @State private var guide = ""
    @State private var sure = false

    var body: some View {
        Form {
            SwiftUI.Group {
            Section("Name") { TextField("Name", text: $name).onSubmit(save) }
            Section {
                TextField("Link to a TV guide (optional)", text: $guide).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(save)
            } footer: { Text("An XMLTV link, for sources that come without a guide.") }
            Section {
                if model.current?.id != source.id { Button("Use this source") { model.select(source); dismiss() } }
                else { Button("Load again") { model.refresh() }.disabled(model.loading) }
            }
            Section { Button("Remove this source", role: .destructive) { sure = true } }
            }
            .listRowBackground(Color.panel)
        }
        .scrollContentBackground(.hidden).nightBackground()
        .navigationTitle(source.name).navigationBarTitleDisplayMode(.inline)
        .onAppear { name = source.name; guide = source.guide ?? "" }
        .onDisappear(perform: save)
        .confirmationDialog("Remove \(source.name)? Its favourites and places in films go too.", isPresented: $sure, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { model.remove(source); dismiss() }
        }
    }
    private func save() {
        guard let now = model.sources.first(where: { $0.id == source.id }) else { return } // removed
        let n = name.trimmingCharacters(in: .whitespaces), g = guide.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty, n != now.name { model.rename(source, n) }
        if g != (now.guide ?? ""), g.isEmpty || URL(string: g)?.host != nil { model.setGuide(source, g.isEmpty ? nil : g) }
    }
}

// MARK: lock

struct CodeField: View {
    let title: String
    let done: (String) -> Bool
    @State private var typed = ""
    @State private var wrong = false
    @FocusState private var focus: Bool
    var body: some View {
        VStack(spacing: 16) {
            Text(title).font(.headline).multilineTextAlignment(.center)
            SecureField("4 digits", text: $typed)
                .keyboardType(.numberPad).multilineTextAlignment(.center).font(.title.monospacedDigit())
                .frame(width: 160).padding(12).background(Color.panel, in: RoundedRectangle(cornerRadius: 12)).focused($focus)
                .onChange(of: typed) { t in
                    let d = String(t.filter { $0.isNumber }.prefix(4))
                    if d != t { typed = d; return }
                    if d.count == 4 { wrong = !done(d); typed = "" } else if !d.isEmpty { wrong = false }
                }
            Text(wrong ? "That's not the code." : " ").font(.footnote).foregroundStyle(Color.beak)
        }
        .padding(32)
        .onAppear { focus = true }
    }
}

struct UnlockRow: View {
    @EnvironmentObject var model: AppModel
    @State private var ask = false
    var body: some View {
        Button { if model.unlocked { model.setUnlocked(false) } else { ask = true } } label: {
            Label(model.unlocked ? "Hide locked groups again" : "Show locked groups", systemImage: model.unlocked ? "eye.slash" : "eye")
        }
        .sheet(isPresented: $ask) {
            CodeField(title: "Type your code") { c in
                guard c == Keychain.get("lock") else { return false }
                model.setUnlocked(true); ask = false; return true
            }
            .presentationDetents([.medium])
        }
    }
}

struct LockView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var first: String?
    @State private var open = false
    @State private var typed = ""

    var body: some View {
        NavigationStack {
            SwiftUI.Group {
                if open {
                    List(model.allGroups.filter { typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) }) { g in
                        Button { model.toggleLock(g) } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(g.name).foregroundStyle(.white)
                                    Text(g.kind == .live ? "Live" : g.kind == .movie ? "Movies" : "Series").font(.caption).foregroundStyle(Color.quiet)
                                }
                                Spacer()
                                Image(systemName: model.isLocked(g) ? "lock.fill" : "lock.open").foregroundStyle(model.isLocked(g) ? Color.lark : Color.quiet)
                            }
                        }
                        .accessibilityValue(model.isLocked(g) ? "Locked" : "Open")
                    }
                    .searchable(text: $typed, prompt: "Find a group")
                } else if Keychain.get("lock") != nil {
                    CodeField(title: "Type your code") { c in open = c == Keychain.get("lock"); return open }
                } else if first == nil {
                    CodeField(title: "Choose a 4-digit code. If you forget it, remove the source and add it again.") { first = $0; return true }
                } else {
                    CodeField(title: "Type it once more") { c in
                        guard c == first else { first = nil; return false }
                        open = Keychain.set("lock", c); return open
                    }
                    .id("again")
                }
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .nightBackground()
            .navigationTitle("Locked groups").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: Pro, about

struct ProView: View {
    @EnvironmentObject var pro: Pro
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        if pro.bought, !pro.owned {
            NavigationStack { DevicesView().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } } }
                .onChange(of: pro.owned) { if $0 { dismiss() } }
        } else { ProOffer() }
    }
}

struct ProOffer: View {
    @EnvironmentObject var pro: Pro
    @Environment(\.dismiss) private var dismiss
    private let parts: [(String, String, String)] = [
        ("square.stack.3d.up.fill", "As many sources as you like", "Home, cabin, family: switch between them in a tap."),
        ("calendar", "The whole TV guide", "Everything on a channel for the next two days."),
        ("pip.fill", "Small window", "Keep watching while you use other apps."),
        ("lock.fill", "Locked groups", "Hide what isn't for everyone behind a code."),
    ]
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Image("Lark").resizable().scaledToFit().frame(width: 150).frame(maxWidth: .infinity).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Sofalark Pro").font(.largeTitle.weight(.heavy))
                        Text("Pay once and keep it. No subscription. Use it on up to \(Seats.limit) of your devices at a time.").foregroundStyle(Color.quiet)
                    }
                    ForEach(parts, id: \.1) { p in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: p.0).font(.title3).foregroundStyle(Color.lark).frame(width: 30)
                            VStack(alignment: .leading, spacing: 2) { Text(p.1).font(.headline); Text(p.2).font(.subheadline).foregroundStyle(Color.quiet) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let m = pro.message { Text(m).font(.subheadline).foregroundStyle(Color.lark) }
                    Button { Task { await pro.buy() } } label: {
                        if pro.busy { ProgressView().tint(Color.night) } else { Text(pro.product.map { "Get Pro for \($0.displayPrice)" } ?? "Get Pro") }
                    }
                    .buttonStyle(LarkButton()).disabled(pro.busy)
                    Button("Restore purchase") { Task { await pro.restore() } }.frame(maxWidth: .infinity, minHeight: 44).disabled(pro.busy)
                    HStack(spacing: 24) { Link("Terms of use", destination: Links.terms); Link("Privacy", destination: Links.privacy) }
                        .font(.footnote).frame(maxWidth: .infinity)
                }
                .padding(24)
            }
            .nightBackground()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { pro.message = nil; await pro.load() }
            .onChange(of: pro.owned) { if $0 { dismiss() } }
        }
    }
}

/// The devices Pro is on, and a way to free a place for a new one.
struct DevicesView: View {
    @EnvironmentObject var pro: Pro
    @State private var going: Seats.Device?
    @State private var naming: Seats.Device?
    @State private var name = ""

    var body: some View {
        List {
            SwiftUI.Group {
                if !pro.owned {
                    Section {
                        Text(pro.devices.count >= Seats.limit ? "Pro is already on \(Seats.limit) devices. Remove one you don't use anymore and Pro turns on here."
                                                              : "Pro is off on this device. There is room for it.")
                        if pro.devices.count < Seats.limit { Button("Turn Pro on here") { pro.useHere() } }
                    }
                }
                Section {
                    ForEach(pro.devices) { d in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name).fontWeight(.semibold)
                                Text(d.id == pro.me ? "This device" : "Last used \(d.seen.formatted(date: .abbreviated, time: .omitted))").font(.footnote).foregroundStyle(Color.quiet)
                            }
                            Spacer()
                            Button { name = d.name; naming = d } label: { Image(systemName: "pencil").frame(width: 44, height: 44) }
                                .accessibilityLabel("Rename \(d.name)")
                            Button { going = d } label: { Image(systemName: "minus.circle.fill").frame(width: 44, height: 44) }
                                .foregroundStyle(Color.beak).accessibilityLabel("Remove \(d.name)")
                        }
                        .buttonStyle(.borderless)
                    }
                } header: { Text("\(pro.devices.count) of \(Seats.limit) devices") } footer: {
                    Text("Removing a device turns Pro off there and makes room for another. The list is kept in your own iCloud, so changes can take a few minutes to reach your other devices.")
                }
            }
            .listRowBackground(Color.panel)
        }
        .scrollContentBackground(.hidden).nightBackground()
        .navigationTitle("Your devices").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(going.map { $0.id == pro.me ? "Turn Pro off on this device?" : "Remove \($0.name)?" } ?? "", isPresented: Binding(get: { going != nil }, set: { if !$0 { going = nil } }), titleVisibility: .visible, presenting: going) { d in
            Button("Remove", role: .destructive) { pro.remove(d) }
        }
        .alert("Name", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { d in
            TextField("Name", text: $name)
            Button("Save") { if !name.trimmingCharacters(in: .whitespaces).isEmpty { pro.rename(d, name) } }
            Button("Cancel", role: .cancel) {}
        }
        .task { await pro.refresh() }
    }
}

struct AboutView: View {
    var body: some View {
        let i = Bundle.main.infoDictionary
        List {
            SwiftUI.Group {
            Section {
                LabeledContent("Version", value: "\(i?["CFBundleShortVersionString"] as? String ?? "?") (\(i?["CFBundleVersion"] as? String ?? "?"))")
            }
            Section("What Sofalark is") {
                Text("Sofalark plays channels and videos from sources you add yourself. It comes with no channels, playlists or subscriptions.")
            }
            Section("Platform shelves") {
                Text("Which platform a title was made for comes from Wikidata (wikidata.org) and from how your source names its groups. Sofalark isn't connected to these platforms and plays only what your source has.")
            }
            Section("Free films") {
                Text("Big Buck Bunny, Sintel, Tears of Steel and Elephants Dream are open films by the Blender Foundation (blender.org), shared under the Creative Commons Attribution licence.")
            }
            }
            .listRowBackground(Color.panel)
        }
        .scrollContentBackground(.hidden).nightBackground()
        .navigationTitle("About").navigationBarTitleDisplayMode(.inline)
    }
}
