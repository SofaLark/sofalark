import SofalarkCore
import SwiftUI

/// The TVs without AirPlay that were found, and what to do when there is none.
struct PickTV: View {
    @ObservedObject private var tvs = TVs.shared
    @State private var typing = false
    @State private var typed = ""
    let choose: (TV) -> Void
    let close: () -> Void
    var body: some View {
        NavigationStack {
            List {
                SwiftUI.Group {
                    Section {
                        ForEach(tvs.found) { t in Button { choose(t) } label: { Label(t.name, systemImage: "tv") } }
                        if tvs.searching { HStack(spacing: 14) { ProgressView(); Text("Looking for TVs…").foregroundStyle(Color.quiet) } }
                        else {
                            if tvs.found.isEmpty, !tvs.blocked { Text(tvs.offWifi ? "This phone isn't on Wi-Fi. Connect it to the same network as the TV." : "No TV was found. The TV has to be on, and in the same network as this phone (not a guest Wi-Fi).").foregroundStyle(Color.quiet) }
                            if tvs.found.isEmpty, tvs.vpn { Text("A VPN is on, and it can hide the TV. Turn it off for a moment, then look again.").foregroundStyle(Color.lark) }
                        }
                        if tvs.blocked {
                            Text("iPhone doesn't let Sofalark look for TVs yet. Choose Allow when it asks, or turn on Local Network for Sofalark in Settings.").foregroundStyle(Color.lark)
                            Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                        }
                        if !tvs.searching {
                            Button("Look again") { tvs.search() }
                            if typing {
                                TextField("IP address, for example 192.168.1.25", text: $typed).keyboardType(.numbersAndPunctuation).autocorrectionDisabled().textInputAutocapitalization(.never)
                                if let w = tvs.trouble { Text(w).foregroundStyle(Color.lark) }
                                Button("Find this TV") { tvs.search(at: typed.trimmingCharacters(in: .whitespaces)) }.disabled(Dlna.number(typed.trimmingCharacters(in: .whitespaces)) == nil)
                            } else { Button("Type the TV's address") { typing = true } }
                            if tvs.found.isEmpty, !tvs.details.isEmpty { Text("Details: \(tvs.details)").font(.footnote).foregroundStyle(Color.quiet) }
                        }
                    } footer: { Text("For TVs without AirPlay: most Samsung, LG, Sony, Philips and Panasonic TVs. If yours has AirPlay, that works better: use the other button. If no TV shows up, look in the phone's Settings, under Privacy, Local Network, whether Sofalark is on.") }
                }
                .listRowBackground(Color.panel)
            }
            .scrollContentBackground(.hidden).nightBackground()
            .navigationTitle("Play on a TV").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: close) } }
        }
        .preferredColorScheme(.dark).tint(.lark)
        .onAppear { tvs.search() }
    }
}

/// What plays on such a TV while the app is used for something else.
struct OnOtherTV: View {
    @ObservedObject private var tvs = TVs.shared
    @State private var open = false
    var body: some View {
        if let p = tvs.item {
            HStack(spacing: 4) {
                Button { open = true } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(tvs.busy ? tvs.note ?? "" : tvs.carried ? "On \(tvs.tv?.name ?? "your TV"), keep the app open" : "Playing on \(tvs.tv?.name ?? "your TV")").font(.caption).foregroundStyle(Color.quiet).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading).contentShape(Rectangle())
                }
                .accessibilityHint("Opens the remote")
                if tvs.busy { ProgressView().frame(width: 48, height: 48) }
                else { Button { tvs.toggle() } label: { Image(systemName: tvs.paused ? "play.fill" : "pause.fill").frame(width: 48, height: 48) }.accessibilityLabel(tvs.paused ? "Play" : "Pause") }
                Button { tvs.stop() } label: { Image(systemName: "stop.fill").frame(width: 48, height: 48) }.accessibilityLabel("Stop on the TV")
            }
            .buttonStyle(.plain).padding(.leading, 16).padding(.trailing, 4).background(Color.velvet)
            .sheet(isPresented: $open) { RemoteView() }
        }
    }
}

/// The phone as the TV's remote.
struct RemoteView: View {
    @ObservedObject private var tvs = TVs.shared
    @Environment(\.dismiss) private var dismiss
    @State private var drag: Double?
    private func time(_ s: Double) -> String { let t = Int(s); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60) }
    var body: some View {
        NavigationStack {
            ScrollView {
                if let p = tvs.item {
                    VStack(spacing: 20) {
                        Color.panel.frame(width: p.live ? 220 : 150, height: p.live ? 124 : 225)
                            .overlay { Picture(address: p.episode?.art ?? p.entry.art, size: 225, fill: !p.live, fallback: p.title) }.clipShape(RoundedRectangle(cornerRadius: 14))
                        VStack(spacing: 4) { Text(p.title).font(.title3.weight(.bold)); if !p.subtitle.isEmpty { Text(p.subtitle).font(.subheadline).foregroundStyle(Color.quiet) } }.multilineTextAlignment(.center)
                        if let n = tvs.note { Text(n).font(.footnote).foregroundStyle(Color.lark).multilineTextAlignment(.center) }
                        if tvs.carried, !tvs.busy { Text("Keep Sofalark open on this phone: the TV gets this through it.").font(.footnote).foregroundStyle(Color.quiet).multilineTextAlignment(.center) }
                        if tvs.busy { ProgressView() }
                        if !p.live, tvs.length > 0 {
                            let at = drag ?? min(tvs.seconds, tvs.length)
                            VStack(spacing: 2) {
                                Slider(value: Binding(get: { at }, set: { drag = $0 }), in: 0...tvs.length) { moving in if !moving, let d = drag { tvs.seek(d); drag = nil } }.disabled(tvs.busy).accessibilityLabel("Place in the film")
                                HStack { Text(time(at)); Spacer(); Text("-" + time(max(0, tvs.length - at))) }.font(.caption.monospacedDigit()).foregroundStyle(Color.quiet)
                            }
                        }
                        HStack(spacing: 34) {
                            if !p.live { Button { tvs.seek(tvs.seconds - 30) } label: { Image(systemName: "gobackward.30").font(.title) }.accessibilityLabel("30 seconds back") }
                            Button { tvs.toggle() } label: { Image(systemName: tvs.paused ? "play.fill" : "pause.fill").font(.largeTitle).foregroundStyle(Color.night).frame(width: 76, height: 76).background(Color.lark, in: Circle()) }
                                .disabled(tvs.busy).accessibilityLabel(tvs.paused ? "Play" : "Pause")
                            if !p.live { Button { tvs.seek(tvs.seconds + 30) } label: { Image(systemName: "goforward.30").font(.title) }.accessibilityLabel("30 seconds ahead") }
                        }
                        if !tvs.queue.isEmpty { Button("Next episode") { tvs.next() }.buttonStyle(LarkButton(strong: false)) }
                        Button("Stop on the TV") { tvs.stop() }.buttonStyle(LarkButton(strong: false))
                    }
                    .padding(24)
                }
            }
            .nightBackground()
            .navigationTitle("Playing on \(tvs.tv?.name ?? "your TV")").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onChange(of: tvs.item == nil) { if $0 { dismiss() } }
    }
}
