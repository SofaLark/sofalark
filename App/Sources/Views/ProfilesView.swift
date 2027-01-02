import SofalarkCore
import SwiftUI

/// Who's watching: the household's profiles, each with its own favourites and place in what's playing, synced across a
/// person's devices. Picking one here is the "Who's watching?" choice; a new device starts with none chosen.
struct ProfilesView: View {
    /// When shown as the launch "Who's watching?" prompt: titled accordingly and offers a "Not now" escape.
    var launch = false
    var onSkip: (() -> Void)? = nil
    @EnvironmentObject var model: AppModel
    @State private var adding = false
    @State private var name = ""
    @State private var renaming: Account.Profile?

    var body: some View {
        List {
            Section {
                ForEach(model.profiles) { p in
                    Button { model.choose(profile: p.id) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: p.id == model.profile ? "person.crop.circle.fill" : "person.crop.circle")
                                .foregroundStyle(p.id == model.profile ? Color.lark : Color.quiet)
                            Text(p.name).foregroundStyle(.white)
                            Spacer()
                            if p.id == model.profile { Image(systemName: "checkmark").foregroundStyle(Color.lark) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions(allowsFullSwipe: false) {
                        Button(role: .destructive) { Task { await model.removeProfile(p.id) } } label: { Label("Remove", systemImage: "trash") }
                        Button { name = p.name; renaming = p } label: { Label("Rename", systemImage: "pencil") }.tint(Color.velvet)
                    }
                }
                if model.profiles.isEmpty { Text("No profiles yet.").foregroundStyle(Color.quiet) }
                if model.profiles.count < 8 { Button { name = ""; adding = true } label: { Label("Add a profile", systemImage: "plus") } }
            } header: { Text("Who's watching") }
            footer: { Text("Each profile keeps its own favourites and place in what you're watching, synced across your devices. A new device asks which profile it is, so no one writes over anyone else.") }
            .listRowBackground(Color.panel)
        }
        .scrollContentBackground(.hidden).nightBackground()
        .navigationTitle(launch ? "Who's watching?" : "Profiles").navigationBarTitleDisplayMode(.inline)
        .toolbar { if launch, let onSkip { ToolbarItem(placement: .cancellationAction) { Button("Not now") { onSkip() } } } }
        .task { await model.loadProfiles() }
        .alert("New profile", isPresented: $adding) {
            TextField("Name", text: $name)
            Button("Add") { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { Task { await model.createProfile(n) } } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("A name for this profile, like a first name.") }
        .alert("Rename profile", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Save") { if let r = renaming { let n = name.trimmingCharacters(in: .whitespaces); if !n.isEmpty { Task { await model.renameProfile(r.id, n) } } }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }
}
