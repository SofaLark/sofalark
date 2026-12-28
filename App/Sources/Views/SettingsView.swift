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
                            Label(pro.owned ? "Pro, on \(pro.devices.count) of \(Seats.limit) devices" : "Pro isn't on for this device", systemImage: pro.owned ? "heart.fill" : "exclamationmark.triangle.fill")
                        }
                    }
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
                        Text("Pay once and keep it. No subscription. Use it on up to \(Seats.limit) devices at a time.").foregroundStyle(Color.quiet)
                    }
                    if let r = reason { Text(r).font(.headline).foregroundStyle(Color.lark).fixedSize(horizontal: false, vertical: true) }
                    ForEach(parts, id: \.1) { p in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: p.0).font(.title3).foregroundStyle(Color.lark).frame(width: 30)
                            VStack(alignment: .leading, spacing: 2) { Text(p.1).font(.headline); Text(p.2).font(.subheadline).foregroundStyle(Color.quiet) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if pro.signIn?.state == .nopro { Text("You're signed in, but there is no Pro with this email yet. You can get it here, or sign in with this email on the phone that bought it.").font(.subheadline).foregroundStyle(Color.lark) }
                    if let m = pro.message { Text(m).font(.subheadline).foregroundStyle(Color.lark) }
                    Button("Restore purchase") { Task { await pro.restore() } }.frame(maxWidth: .infinity, minHeight: 44).disabled(pro.busy)
                    if pro.canSignIn, pro.signIn == nil {
                        Button("Sign in to use Pro from another phone") { signIn = true }.frame(maxWidth: .infinity, minHeight: 44).disabled(pro.busy)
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

/// The devices Pro is on, and a way to free a place for a new one.
struct DevicesView: View {
    @EnvironmentObject var pro: Pro
    @State private var going: Seats.Device?
    @State private var naming: Seats.Device?
    @State private var name = ""
    @State private var signIn = false
    @State private var prove: Seats.Device?

    var body: some View {
        List {
            SwiftUI.Group {
                if let m = pro.message { Section { Text(m).foregroundStyle(Color.lark) } }
                if let e = pro.elsewhere { Elsewhere(email: e) }
                if !pro.owned { Section { off } }
                if pro.bought || (pro.signIn != nil && pro.signIn?.state != .nopro) { list }
                if pro.canSignIn {
                    if let s = pro.signIn { SignedIn(state: s) } else if pro.bought {
                        Section {
                            Button { signIn = true } label: { Label("Use Pro on another phone", systemImage: "iphone") }
                        } footer: {
                            Text("Sign in here with your email. Then sign in with the same email on the other phone. It takes one of your \(Seats.limit) places, and you can take it back any time.")
                        }
                    }
                }
            }
            .listRowBackground(Color.panel)
        }
        .scrollContentBackground(.hidden).nightBackground()
        .navigationTitle(pro.bought || pro.signIn?.owner == true ? "Your devices" : "Devices").navigationBarTitleDisplayMode(.inline)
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
        .task { pro.message = nil; await pro.refresh() }
    }

    @ViewBuilder private var off: some View {
        if pro.signIn == nil, !pro.bought {
            Text("This phone is signed out, and Pro is off here.")
        } else if pro.signIn?.state == .nopro, !pro.bought {
            Text("There is no Pro with this email yet. If Pro was bought on another phone, open Settings there, then the Pro line, and sign in with this same email.")
        } else if pro.devices.count >= Seats.limit {
            Text("Pro is already on \(Seats.limit) devices. Remove one you don't use anymore and Pro turns on here.")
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
        } header: { Text("\(pro.devices.count) of \(Seats.limit) devices") } footer: {
            Text(pro.shared ? "Removing a device turns Pro off there and makes room for another. It can take until Sofalark is opened there again."
                            : "Removing a device turns Pro off there and makes room for another. The list is kept in your own iCloud, so changes can take a few minutes to reach your other devices.")
        }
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
    var body: some View {
        Section {
            LabeledContent("Signed in", value: state.email)
            // The buyer's own phone has Pro from the App Store: turning it off here is what the list is for.
            if !pro.bought { Button("Sign out") { leave = true }.disabled(pro.busy) }
            Button("Delete this sign-in", role: .destructive) { delete = true }.disabled(pro.busy)
        } footer: {
            if state.owner { Text("To use Pro on another phone, tap Settings there, then Get Sofalark Pro, then Sign in, and use the same email.") }
        }
        .confirmationDialog("Sign out? Pro turns off on this phone.", isPresented: $leave, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { pro.message = await pro.signOut() } }
        }
        .confirmationDialog("Delete the sign-in? The email address and the list of devices are deleted, and Pro turns off on phones that didn't buy it. The purchase stays with the buyer's Apple Account.", isPresented: $delete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if state.manage { erase() } else { prove = true } }
        }
        .sheet(isPresented: $prove) { ProveView(what: "To delete the sign-in") { erase() } }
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
                        Text("We sent a 6-digit code to \(typed). If that isn't your own email, ask its owner to read the code to you.").foregroundStyle(Color.quiet)
                        SixDigits { c in
                            wrong = await pro.signIn(email: typed, code: c)
                            if wrong == nil { dismiss() }
                        }
                        if let w = wrong { Text(w).font(.subheadline).foregroundStyle(Color.beak) }
                        Button("Send a new code") { Task { wrong = await pro.sendCode(to: typed) } }.frame(minHeight: 44).disabled(pro.busy)
                        Button("Use another email") { sent = false; wrong = nil }.frame(minHeight: 44).disabled(pro.busy)
                    } else {
                        Text("Sign in").font(.title.weight(.heavy))
                        Text(pro.bought ? "Use your email, and Pro can also be on phones with another Apple Account. No password: you get a code each time."
                                        : "Use the email of the person who bought Pro. They get a code, and this phone takes one of their \(Seats.limit) places.").foregroundStyle(Color.quiet)
                        TextField("Email", text: $email)
                            .keyboardType(.emailAddress).textContentType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(14).background(Color.panel, in: RoundedRectangle(cornerRadius: 12)).onSubmit(send)
                        if let w = wrong { Text(w).font(.subheadline).foregroundStyle(Color.beak) }
                        Button(action: send) { if pro.busy { ProgressView().tint(Color.night) } else { Text("Send the code") } }
                            .buttonStyle(LarkButton()).disabled(pro.busy || typed.isEmpty)
                        Text("We keep the email address, the purchase and the list of devices, and nothing about what you watch. You can delete it in the app at any time.").font(.footnote).foregroundStyle(Color.quiet)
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
            Section("Platform shelves") {
                Text("Which platform a title was made for comes from Wikidata (wikidata.org) and from how your source names its groups. Sofalark isn't connected to these platforms and plays only what your source has.")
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
