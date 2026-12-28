import SofalarkCore
import SwiftUI

/// Which groups show, sorted by the country or language they begin with. A whole country goes with one tap. No code: that is what `LockView` is for.
struct GroupsView: View {
    @EnvironmentObject var model: AppModel
    @State private var kind = Kind.live
    @State private var typed = ""
    @State private var open: Set<String> = []

    var body: some View {
        let all = model.openGroups, kinds = Kind.allCases.filter { k in all.contains { $0.kind == k } }
        let here = all.filter { $0.kind == kind }, regions = Region.of(here)
        List {
            SwiftUI.Group {
                if kinds.count > 1 {
                    Picker("Kind", selection: $kind) { ForEach(kinds, id: \.self) { Text($0 == .live ? "Live" : $0 == .movie ? "Movies" : "Series").tag($0) } }
                        .pickerStyle(.segmented).listRowSeparator(.hidden)
                }
                if here.isEmpty { Text("This source has no groups yet.").foregroundStyle(Color.quiet) }
                if regions.isEmpty || !typed.isEmpty {
                    ForEach(here.filter { typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) }) { tick($0) }
                } else {
                    ForEach(regions) { r in
                        let gone = r.groups.filter(model.isHidden).count
                        DisclosureGroup(isExpanded: Binding(get: { open.contains(r.name) }, set: { if $0 { open.insert(r.name) } else { open.remove(r.name) } })) {
                            ForEach(r.groups) { tick($0) }
                        } label: {
                            HStack(spacing: 12) {
                                Button { model.hide(r.groups, gone == 0) } label: {
                                    Image(systemName: gone == 0 ? "checkmark.square.fill" : gone == r.groups.count ? "square" : "minus.square.fill").font(.title3).frame(width: 36, height: 44)
                                }
                                .buttonStyle(.borderless).foregroundStyle(gone == r.groups.count ? Color.quiet : Color.lark)
                                .accessibilityLabel("All of \(r.name)").accessibilityValue(gone == 0 ? "shown" : gone == r.groups.count ? "hidden" : "partly shown")
                                Text(r.name).font(.headline).foregroundStyle(.white)
                                Spacer()
                                Text(gone == 0 ? "\(r.groups.count)" : "\(r.groups.count - gone) of \(r.groups.count)").font(.footnote).foregroundStyle(Color.quiet)
                            }
                        }
                    }
                }
            }
            .listRowBackground(Color.panel)
        }
        .searchable(text: $typed, prompt: "Find a group")
        .scrollContentBackground(.hidden).nightBackground()
        .navigationTitle("Show or hide groups").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { if here.contains(where: model.isHidden) { Button("Show all") { model.hide(here, false) } } } }
        .onAppear { if let k = kinds.first, !kinds.contains(kind) { kind = k } }
        .onDisappear { model.sortAgain() } // sorting tens of thousands of titles anew waits until somebody is done here
    }
    private func tick(_ g: SofalarkCore.Group) -> some View {
        let on = !model.isHidden(g)
        return Button { model.hide([g], on) } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.square.fill" : "square").font(.title3).frame(width: 36).foregroundStyle(on ? Color.lark : Color.quiet)
                Text(g.name).foregroundStyle(.white)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}
