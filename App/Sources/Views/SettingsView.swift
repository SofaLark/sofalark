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
    @State private var screens = false
    @State private var lock = false
    @AppStorage(Buffer.key) private var buffer = Buffer.normal.rawValue
    @AppStorage(Sound.key) private var sound = Sound.english.rawValue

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
                    if pro.bought || pro.signIn != nil {
                        NavigationLink { DevicesView() } label: {
                            Label(pro.owned ? pro.sharedBy != nil ? "Pro, shared with you" : "Pro, on \(pro.used) of \(pro.limit) devices" : "Pro isn't on for this device", systemImage: pro.owned ? "heart.fill" : "exclamationmark.triangle.fill")
                        }
                    }
                    if pro.mayAddScreens { Button { screens = true } label: { Label("Add additional screens", systemImage: "rectangle.stack.badge.plus") } }
                    if !pro.bought, !pro.owned, pro.signIn == nil || pro.signIn?.state == .nopro {
                        Button { offer = true } label: { Label("Get Sofalark Pro", systemImage: "sparkles") }
                    }
                }
                Section {
                    Picker(selection: $buffer) { ForEach(Buffer.allCases) { Text($0.word).tag($0.rawValue) } } label: { Label("Buffer size", systemImage: "gauge") }.pickerStyle(.menu)
                } footer: { Text("How much of a video is ready ahead. A bigger buffer helps when playback keeps stopping, but takes a little longer to start. It counts from the next thing you play.") }
                Section {
                    Picker(selection: $sound) { ForEach(Sound.allCases) { Text($0.word).tag($0.rawValue) } } label: { Label("Sound", systemImage: "waveform") }.pickerStyle(.menu)
                } footer: { Text("The sound that plays first when a video has more than one.") }
                if model.canSync {
                    Section {
                        NavigationLink { ProfilesView() } label: { Label(model.profile == nil ? "Choose who's watching" : "Profiles", systemImage: "person.2.fill") }
                    } footer: { Text("Each profile keeps its own favourites and continue-watching, synced across your devices.") }
                }
                Section { NavigationLink { GroupsView() } label: { Label("Show or hide groups", systemImage: "checklist") } }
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
            .sheet(isPresented: $screens) { ScreensView() }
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
    @State private var backup = ""
    @State private var sure = false

    var body: some View {
        Form {
            SwiftUI.Group {
            Section("Name") { TextField("Name", text: $name).onSubmit(save) }
            Section {
                TextField("Link to a TV guide (optional)", text: $guide).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(save)
            } footer: { Text("An XMLTV link, for sources that come without a guide.") }
            if case .login = source.place {
                Section {
                    TextField("Backup server (optional)", text: $backup).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(save)
                } footer: { Text("A second address for the same account. Sofalark moves to it when the first one doesn't answer or a video stands still, and goes on from the same place.") }
            }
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
        .onAppear { name = source.name; guide = source.guide ?? ""; backup = source.backup ?? "" }
        .onDisappear(perform: save)
        .confirmationDialog("Remove \(source.name)? Its favourites and places in films go too.", isPresented: $sure, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { model.remove(source); dismiss() }
        }
    }
    private func save() {
        guard let now = model.sources.first(where: { $0.id == source.id }) else { return } // removed
        let n = name.trimmingCharacters(in: .whitespaces), g = guide.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty, n != now.name { model.rename(source, n) }
        let b = Login.base(backup), none = backup.trimmingCharacters(in: .whitespaces).isEmpty
        if case .login = now.place, b != now.backup, b != nil || none { model.setBackup(source, b) }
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
    var reason: String?
    @EnvironmentObject var pro: Pro
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        if !pro.owned, pro.bought || (pro.signIn != nil && pro.signIn?.state != .nopro) {
            NavigationStack { DevicesView().toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } } }
                .onChange(of: pro.owned) { if $0 { dismiss() } }
        } else { ProOffer(reason: reason) }
    }
}

struct ProOffer: View {
    /// What somebody just wanted to do, when that is why they are here.
    var reason: String?
    @EnvironmentObject var pro: Pro
    @Environment(\.dismiss) private var dismiss
    @State private var signIn = false
    private let parts: [(String, String, String)] = [
        ("film.fill", "Every movie and series", "Without Pro: \(FreeTitles.movies) movies and \(FreeTitles.episodes) episodes. Live channels are always free."),
        ("square.stack.3d.up.fill", "As many sources as you like", "Home, cabin, family: switch between them in a tap."),
        ("calendar", "The whole TV guide", "All channels side by side, for the next two days."),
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
                        Text("Pay once and keep it. No subscription. Use it on up to \(Seats.limit) devices at a time, and add more later if you need them.").foregroundStyle(Color.quiet)
                    }
                    if let r = reason { Text(r).font(.headline).foregroundStyle(Color.lark).fixedSize(horizontal: false, vertical: true) }
                    ForEach(parts, id: \.1) { p in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: p.0).font(.title3).foregroundStyle(Color.lark).frame(width: 30)
                            VStack(alignment: .leading, spacing: 2) { Text(p.1).font(.headline); Text(p.2).font(.subheadline).foregroundStyle(Color.quiet) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let i = pro.signIn?.invite { Invited(by: i) }
                    else if let s = pro.signIn, s.state == .nopro { Text("You're signed in as \(s.email), and there is no Pro with this email yet. You can get it here, or ask someone who has it to add your email.").font(.subheadline).foregroundStyle(Color.lark) }
                    if let m = pro.message { Text(m).font(.subheadline).foregroundStyle(Color.lark) }
                    Button("Restore purchase") { Task { await pro.restore() } }.frame(maxWidth: .infinity, minHeight: 44).disabled(pro.busy)
                    if pro.canSignIn, pro.signIn == nil {
                        VStack(spacing: 0) {
                            Button("Sign in to use Pro") { signIn = true }.frame(maxWidth: .infinity, minHeight: 44).disabled(pro.busy)
                            Text("When someone shares it with you, or you bought it on another phone.").font(.footnote).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
                        }
                    }
                    HStack(spacing: 24) { Link("Terms of use", destination: Links.terms); Link("Privacy", destination: Links.privacy) }
                        .font(.footnote).frame(maxWidth: .infinity)
                }
                .padding(24)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { // always in sight, however small the phone or large the letters
                Button { Task { await pro.buy() } } label: {
                    if pro.busy { ProgressView().tint(Color.night) } else { Text(pro.product.map { "Get Pro for \($0.displayPrice)" } ?? "Get Pro") }
                }
                .buttonStyle(LarkButton()).disabled(pro.busy)
                .padding(.horizontal, 24).padding(.vertical, 12).background(Color.night)
            }
            .nightBackground()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { pro.message = nil; await pro.load() }
            .onChange(of: pro.owned) { if $0 { dismiss() } }
            .sheet(isPresented: $signIn) { SignInView() }
        }
    }
}

/// Somebody added this email to their Pro while this phone was signed in with it.
private struct Invited: View {
    @EnvironmentObject var pro: Pro
    let by: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(by) shares Sofalark Pro with you.").font(.headline).foregroundStyle(Color.lark)
            Button("Turn Pro on here") { Task { pro.message = await pro.join() } }.frame(minHeight: 44).disabled(pro.busy)
            Text("They will see your email and the name of your phone, not what you watch.").font(.footnote).foregroundStyle(Color.quiet)
        }
    }
}

/// The devices Pro is on, a way to free a place for a new one, and the people it is shared with.
struct DevicesView: View {
    @EnvironmentObject var pro: Pro
    @State private var going: Seats.Device?
    @State private var naming: Seats.Device?
    @State private var name = ""
    @State private var signIn = false
    @State private var prove: Seats.Device?
    @State private var add = false
    @State private var out: AccountState.Member?
    @State private var screens = false

    var body: some View {
        List {
            SwiftUI.Group {
                if let m = pro.message { Section { Text(m).foregroundStyle(Color.lark) } }
                if let e = pro.elsewhere, e != pro.sharedBy { Elsewhere(email: e) }
                if !pro.owned { Section { off } }
                if pro.bought || (pro.signIn != nil && pro.signIn?.state != .nopro) { list }
                if let m = pro.signIn?.members { people(m) }
                if pro.canSignIn {
                    if let s = pro.signIn { SignedIn(state: s) } else if pro.bought {
                        Section {
                            Button { signIn = true } label: { Label("Share with family", systemImage: "person.2.fill") }
                        } footer: {
                            Text("Sign in with your email first. Then add the emails of the people you share Pro with, or sign in with your own on another phone. All phones together share your \(pro.limit) devices.")
                        }
                    }
                }
            }
            .listRowBackground(Color.panel)
        }
        .scrollContentBackground(.hidden).nightBackground()
        .navigationTitle(pro.signIn?.members != nil ? "Family and devices" : "Devices").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(going.map { $0.id == pro.me ? "Turn Pro off on this device?" : "Remove \($0.name)?" } ?? "", isPresented: Binding(get: { going != nil }, set: { if !$0 { going = nil } }), titleVisibility: .visible, presenting: going) { d in
            Button("Remove", role: .destructive) { if pro.needsCode(d) { prove = d } else { pro.remove(d) } }
        }
        .alert("Name", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { d in
            TextField("Name", text: $name)
            Button("Save") { if !name.trimmingCharacters(in: .whitespaces).isEmpty { pro.rename(d, name) } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $signIn) { SignInView() }
        .sheet(item: $prove) { d in ProveView(what: "To remove \(d.name)") { pro.remove(d) } }
        .sheet(isPresented: $add) { AddPerson() }
        .sheet(isPresented: $screens) { ScreensView() }
        .confirmationDialog(out.map { "Stop sharing Pro with \($0.email)?" } ?? "", isPresented: Binding(get: { out != nil }, set: { if !$0 { out = nil } }), titleVisibility: .visible, presenting: out) { m in
            Button("Stop sharing", role: .destructive) { Task { pro.message = await pro.remove(member: m.id) } }
        } message: { _ in Text("Pro turns off on all their phones.") }
        .task { pro.message = nil; await pro.refresh() }
    }

    @ViewBuilder private var off: some View {
        if pro.signIn == nil, !pro.bought {
            Text("This phone is signed out, and Pro is off here.")
        } else if pro.signIn?.state == .nopro, !pro.bought {
            if let i = pro.signIn?.invite { Invited(by: i) }
            else { Text("There is no Pro with this email yet. Ask the person who has it to add this email: in Sofalark, under Settings, then the Pro line. If you bought it on another phone, sign in there with this same email.") }
        } else if pro.used >= pro.limit, pro.sharedBy != nil {
            Text(pro.devices.isEmpty ? "All \(pro.limit) devices are in use. Ask the person who shares Pro with you to make room, and Pro turns on here."
                                     : "All \(pro.limit) devices are in use. Remove a phone of yours you don't use anymore, or ask the person who shares Pro with you to make room.")
        } else if pro.used >= pro.limit {
            Text("Pro is already on \(pro.limit) devices. Remove one you don't use anymore and Pro turns on here.")
        } else {
            Text("Pro is off on this device. There is room for it.")
            Button("Turn Pro on here") { pro.useHere() }.disabled(pro.busy)
        }
    }

    private var list: some View {
        Section {
            ForEach(pro.devices) { d in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.name).fontWeight(.semibold)
                        if let p = pro.person(d) { Text(p).font(.footnote).foregroundStyle(Color.lark).lineLimit(1).truncationMode(.middle) }
                        Text(d.id == pro.me ? "This device" : "Last used \(d.seen.formatted(date: .abbreviated, time: .omitted))").font(.footnote).foregroundStyle(Color.quiet)
                    }
                    Spacer()
                    if !pro.needsCode(d) {
                        Button { name = d.name; naming = d } label: { Image(systemName: "pencil").frame(width: 44, height: 44) }
                            .accessibilityLabel("Rename \(d.name)")
                    }
                    Button { going = d } label: { Image(systemName: "minus.circle.fill").frame(width: 44, height: 44) }
                        .foregroundStyle(Color.beak).accessibilityLabel("Remove \(d.name)")
                }
                .buttonStyle(.borderless)
            }
            if pro.mayAddScreens { Button { screens = true } label: { Label("Add additional screens", systemImage: "rectangle.stack.badge.plus") } }
        } header: { Text("\(pro.used) of \(pro.limit) devices") } footer: {
            Text(pro.sharedBy != nil ? "Your own phones are listed here. The rest are used by the person who shares Pro with you and others they added."
                : pro.signIn?.members?.isEmpty == false ? "Removing a device turns Pro off there and makes room for another. Someone you share with can sign in again on it: to stop that, stop sharing with them below."
                : pro.shared ? "Removing a device turns Pro off there and makes room for another. It can take until Sofalark is opened there again."
                            : "Removing a device turns Pro off there and makes room for another. The list is kept in your own iCloud, so changes can take a few minutes to reach your other devices.")
        }
    }
}

extension DevicesView {
    fileprivate func people(_ all: [AccountState.Member]) -> some View {
        Section {
            ForEach(all) { m in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.email).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        Text(!m.joined ? "Hasn't signed in yet" : m.devices == 0 ? "No phone right now" : m.devices == 1 ? "1 phone" : "\(m.devices) phones").font(.footnote).foregroundStyle(Color.quiet)
                    }
                    Spacer()
                    if !m.joined { ShareLink(item: AddPerson.message(m.email)) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }.accessibilityLabel("Send instructions to \(m.email)") }
                    Button { out = m } label: { Image(systemName: "minus.circle.fill").frame(width: 44, height: 44) }
                        .foregroundStyle(Color.beak).accessibilityLabel("Stop sharing with \(m.email)")
                }
                .buttonStyle(.borderless)
            }
            if all.count < pro.signIn?.most ?? 4 { Button { add = true } label: { Label("Add someone", systemImage: "person.badge.plus") }.disabled(pro.busy) }
        } header: { Text("Shared with") } footer: {
            Text("They sign in with their own email and get their own code. Only you can add and remove people.")
        }
    }
}

/// More devices than the first five: choose how many, see what it costs, pay once.
struct ScreensView: View {
    @EnvironmentObject var pro: Pro
    @Environment(\.dismiss) private var dismiss
    @State private var count = 1
    @State private var signIn = false
    @State private var added: Int?
    private var left: Int { pro.signIn?.screens ?? 0 }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let n = added {
                        Text(n == 1 ? "1 screen added" : "\(n) screens added").font(.title.weight(.heavy))
                        Text("Sofalark Pro now works on up to \(pro.limit) devices at a time. Sign in on the new ones with your email, or add the email of someone you share with.").foregroundStyle(Color.quiet)
                        Button("Done") { dismiss() }.buttonStyle(LarkButton())
                    } else {
                        Text("Add additional screens").font(.title.weight(.heavy))
                        Text("Each one lets Sofalark Pro run on one more phone, tablet or TV at a time. You pay once and keep them.").foregroundStyle(Color.quiet)
                        if pro.signIn == nil {
                            Text("Extra screens are kept with your email, so they work on every kind of device. Sign in first.")
                            Button("Sign in") { signIn = true }.buttonStyle(LarkButton())
                        } else if pro.signIn?.screens == nil {
                            Text("To add screens, sign out on this phone and sign in again with your email. It is under Settings, then the Pro line.")
                        } else if left == 0 {
                            Text("You have \(pro.limit) screens, the most one account can have.").font(.headline)
                        } else { choose }
                    }
                    if let m = pro.message { Text(m).font(.subheadline).foregroundStyle(Color.lark) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }
            .nightBackground()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(isPresented: $signIn) { SignInView() }
            .task { pro.message = nil; await pro.load(); await pro.refresh() }
            .onChange(of: left) { if count > $0 { count = max(1, $0) } }
        }
    }
    @ViewBuilder private var choose: some View {
        Stepper(value: $count, in: 1...max(1, min(left, 10))) { Text(count == 1 ? "1 screen" : "\(count) screens").font(.title3.weight(.bold)) }
            .padding(14).background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
        VStack(spacing: 10) {
            row("Screens now", "\(pro.limit)")
            row("After this", "\(pro.limit + count)")
            if let one = pro.price(of: 1), let all = pro.price(of: count) { row("\(count) × \(one)", all).font(.headline) }
        }
        Button { let n = count; Task { if await pro.buyScreens(n) { added = n } } } label: {
            if pro.busy { ProgressView().tint(Color.night) } else { Text(pro.price(of: count).map { "Pay \($0)" } ?? "Continue") }
        }
        .buttonStyle(LarkButton()).disabled(pro.busy)
        Text("If you delete your Sofalark sign-in, the extra screens go with it.").font(.footnote).foregroundStyle(Color.quiet)
    }
    private func row(_ a: String, _ b: String) -> some View { HStack { Text(a); Spacer(); Text(b) }.accessibilityElement(children: .combine) }
}

/// An email that may use this Pro, then a message for that person: we send none ourselves.
private struct AddPerson: View {
    @EnvironmentObject var pro: Pro
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var added: String?
    @State private var wrong: String?
    static func message(_ email: String) -> String {
        "I'm sharing my Sofalark Pro with you. Get the app at https://sofalark.com, open Settings, tap Get Sofalark Pro, then Sign in to use Pro, and sign in with \(email). You'll get a code by email."
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let a = added {
                        Text("Now let them know").font(.title.weight(.heavy))
                        Text("\(a) can use your Pro. Sofalark doesn't email them, so send them how it works:").foregroundStyle(Color.quiet)
                        Text(Self.message(a)).font(.subheadline).padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
                        ShareLink(item: Self.message(a)) { Text("Send it") }.buttonStyle(LarkButton())
                        Button("Done") { dismiss() }.frame(maxWidth: .infinity, minHeight: 44)
                    } else {
                        Text("Add someone").font(.title.weight(.heavy))
                        Text("Type the email of a person you share Pro with. They sign in with it and get their own code. Each of their phones takes one of your \(pro.limit) devices.").foregroundStyle(Color.quiet)
                        TextField("Their email", text: $email)
                            .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(14).background(Color.panel, in: RoundedRectangle(cornerRadius: 12)).onSubmit(go).onChange(of: email) { _ in wrong = nil }
                        if let w = wrong { Text(w).font(.subheadline).foregroundStyle(Color.beak) }
                        Button(action: go) { if pro.busy { ProgressView().tint(Color.night) } else { Text("Add") } }
                            .buttonStyle(LarkButton()).disabled(pro.busy || typed.isEmpty)
                        Text("Check the spelling: whoever has this email can use your Pro. We keep it until you remove it.").font(.footnote).foregroundStyle(Color.quiet)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }
            .nightBackground()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
    private var typed: String { email.trimmingCharacters(in: .whitespaces).lowercased() }
    private func go() {
        guard !typed.isEmpty, !pro.busy else { return }
        Task { wrong = await pro.add(member: typed); if wrong == nil { added = typed } }
    }
}

/// The purchase on this phone is already used with another email: offer to bring it over.
private struct Elsewhere: View {
    @EnvironmentObject var pro: Pro
    let email: String
    @State private var sure = false
    var body: some View {
        Section {
            Text("The purchase on this phone is used with \(email).")
            Button("Use it with this email instead") { sure = true }.disabled(pro.busy)
        }
        .confirmationDialog("Pro turns off on the devices that are signed in with \(email).", isPresented: $sure, titleVisibility: .visible) {
            Button("Use it with this email") { Task { pro.message = await pro.moveHere() } }
        }
    }
}

private struct SignedIn: View {
    @EnvironmentObject var pro: Pro
    let state: AccountState
    @State private var leave = false
    @State private var delete = false
    @State private var prove = false
    @State private var mine = false
    @State private var part = false
    /// Signed in before 1.4 with a code that may have been read out: it has to be shown once that this is the buyer.
    private var unsure: Bool { state.admin == false && state.plan == nil && state.state != .nopro && !pro.bought }
    var body: some View {
        Section {
            LabeledContent("Signed in", value: state.email)
            if let p = state.plan {
                LabeledContent("Shared by", value: p)
                Button("Stop using their Pro") { part = true }.disabled(pro.busy)
            }
            if unsure { Button("This is my email: manage family and devices") { mine = true }.disabled(pro.busy) }
            // The buyer's own phone has Pro from the App Store: turning it off here is what the list is for.
            if !pro.bought { Button("Sign out") { leave = true }.disabled(pro.busy) }
            Button("Delete this sign-in", role: .destructive) { delete = true }.disabled(pro.busy)
        } footer: {
            if state.admin == true { Text("On another phone of your own, tap Settings, then Get Sofalark Pro, then Sign in to use Pro, with this same email.") }
        }
        .confirmationDialog("Stop using the Pro of \(state.plan ?? "someone else")? It turns off on all your phones.", isPresented: $part, titleVisibility: .visible) {
            Button("Stop using it", role: .destructive) { Task { pro.message = await pro.leave() } }
        }
        .confirmationDialog("Sign out? Pro turns off on this phone.", isPresented: $leave, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { pro.message = await pro.signOut() } }
        }
        .confirmationDialog("Delete the sign-in? The email address and the list of devices are deleted, and Pro turns off for people you share with and on phones that didn't buy it. Pro itself stays with the buyer's Apple Account.\(state.limit > Seats.limit && state.bought == true ? " The \(state.limit - Seats.limit) extra screens you bought are lost." : "")", isPresented: $delete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if state.manage { erase() } else { prove = true } }
        }
        .sheet(isPresented: $prove) { ProveView(what: "To delete the sign-in") { erase() } }
        .sheet(isPresented: $mine) { ProveView(what: "To manage family and devices") {} }
    }
    private func erase() { Task { pro.message = await pro.deleteSignIn() } }
}

/// An email address, then the code that was sent to it.
struct SignInView: View {
    @EnvironmentObject var pro: Pro
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var sent = false
    @State private var wrong: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if sent {
                        Text("Check your email").font(.title.weight(.heavy))
                        Text("We sent a 6-digit code to \(typed).").foregroundStyle(Color.quiet)
                        SixDigits { c in
                            wrong = await pro.signIn(email: typed, code: c)
                            if wrong == nil { dismiss() }
                        }
                        if let w = wrong { Text(w).font(.subheadline).foregroundStyle(Color.beak) }
                        Button("Send a new code") { Task { wrong = await pro.sendCode(to: typed) } }.frame(minHeight: 44).disabled(pro.busy)
                        Button("Use another email") { sent = false; wrong = nil }.frame(minHeight: 44).disabled(pro.busy)
                    } else {
                        Text("Sign in").font(.title.weight(.heavy))
                        Text(pro.bought ? "Use your own email. Then you can share Pro with family and use it on phones with another Apple Account. No password: you get a code each time."
                                        : "Use your own email. If someone shares Pro with you, use the one they added. No password: you get a code each time.").foregroundStyle(Color.quiet)
                        TextField("Email", text: $email)
                            .keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(14).background(Color.panel, in: RoundedRectangle(cornerRadius: 12)).onSubmit(send)
                        if let w = wrong { Text(w).font(.subheadline).foregroundStyle(Color.beak) }
                        Button(action: send) { if pro.busy { ProgressView().tint(Color.night) } else { Text("Send the code") } }
                            .buttonStyle(LarkButton()).disabled(pro.busy || typed.isEmpty)
                        Text("We keep the email address, the purchase, the list of devices and the people you share with, and nothing about what you watch. You can delete it in the app at any time.").font(.footnote).foregroundStyle(Color.quiet)
                        Link("Privacy", destination: Links.privacy).font(.footnote)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }
            .nightBackground()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
    private var typed: String { email.trimmingCharacters(in: .whitespaces) }
    private func send() {
        guard !typed.isEmpty, !pro.busy else { return }
        Task { wrong = await pro.sendCode(to: typed); if wrong == nil { sent = true } }
    }
}

/// A code from the buyer's email, before someone else's device is touched.
struct ProveView: View {
    @EnvironmentObject var pro: Pro
    @Environment(\.dismiss) private var dismiss
    let what: String
    let then: () -> Void
    @State private var wrong: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Is it you?").font(.title.weight(.heavy))
                    Text("\(what), type the code we sent to \(pro.signIn?.email ?? "the buyer's email").").foregroundStyle(Color.quiet)
                    SixDigits { c in
                        wrong = await pro.manage(code: c)
                        if wrong == nil { then(); dismiss() }
                    }
                    if let w = wrong { Text(w).font(.subheadline).foregroundStyle(Color.beak) }
                    Button("Send a new code") { Task { wrong = await pro.sendManageCode() } }.frame(minHeight: 44).disabled(pro.busy)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(24)
            }
            .nightBackground()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { wrong = await pro.sendManageCode() }
        }
    }
}

/// Goes on by itself at the sixth digit. iOS offers the code from Mail above the keyboard.
private struct SixDigits: View {
    @EnvironmentObject var pro: Pro
    let done: (String) async -> Void
    @State private var typed = ""
    @FocusState private var focus: Bool
    var body: some View {
        TextField("6 digits", text: $typed)
            .keyboardType(.numberPad).textContentType(.oneTimeCode).multilineTextAlignment(.center).font(.title.monospacedDigit())
            .padding(12).background(Color.panel, in: RoundedRectangle(cornerRadius: 12)).focused($focus).disabled(pro.busy)
            .onChange(of: typed) { t in
                let d = String(t.filter { ("0"..."9").contains($0) }.prefix(6))
                if d != t { typed = d; return }
                if d.count == 6 {
                    Task {
                        await done(d)
                        typed = ""
                        try? await Task.sleep(nanoseconds: 200_000_000) // the field is off until the answer has been shown
                        focus = true
                    }
                }
            }
            .onAppear { focus = true }
    }
}

struct AboutView: View {
    static let licences = """
    The sound converter uses number tables from oxideav-dts and oxideav-ac3 (github.com/OxideAV).

    MIT License

    Copyright (c) 2026 Karpelès Lab Inc.

    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

    MP3 sound is read by minimp3 (github.com/lieff/minimp3), which its authors gave to the public domain.

    Opus sound is read by libopus (opus-codec.org).

    Copyright 2001-2023 Xiph.Org, Skype Limited, Octasic,
                        Jean-Marc Valin, Timothy B. Terriberry,
                        CSIRO, Gregory Maxwell, Mark Borgerding,
                        Erik de Castro Lopo, Mozilla, Amazon

    Redistribution and use in source and binary forms, with or without
    modification, are permitted provided that the following conditions
    are met:

    - Redistributions of source code must retain the above copyright
    notice, this list of conditions and the following disclaimer.

    - Redistributions in binary form must reproduce the above copyright
    notice, this list of conditions and the following disclaimer in the
    documentation and/or other materials provided with the distribution.

    - Neither the name of Internet Society, IETF or IETF Trust, nor the
    names of specific contributors, may be used to endorse or promote
    products derived from this software without specific prior written
    permission.

    THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
    ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
    LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
    A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER
    OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
    EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
    PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
    PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
    LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
    NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
    SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
    """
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
            Section("Platforms and actors") {
                Text("Which platform a title was made for, and who is in it, comes from Wikidata (wikidata.org) and from your source. Sofalark isn't connected to these platforms and plays only what your source has.")
            }
            Section("Open source") {
                NavigationLink("Licences") {
                    ScrollView {
                        Text(Self.licences).font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(20)
                    }
                    .nightBackground().navigationTitle("Licences").navigationBarTitleDisplayMode(.inline)
                }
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
