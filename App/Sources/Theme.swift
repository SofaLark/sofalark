import SwiftUI

/// Sofalark's colours come from its mark: a yellow lark on bottle-green velvet, with a coral beak.
extension Color {
    static let night = Color(red: 0.027, green: 0.110, blue: 0.098)   // behind everything
    static let velvet = Color(red: 0.055, green: 0.294, blue: 0.263)  // raised surfaces that matter
    static let panel = Color(red: 0.063, green: 0.180, blue: 0.161)   // rows, posters without a picture
    static let lark = Color(red: 0.957, green: 0.714, blue: 0.173)    // what can be tapped or is on now
    static let beak = Color(red: 0.949, green: 0.337, blue: 0.227)    // live, warnings
    static let quiet = Color(red: 0.659, green: 0.769, blue: 0.741)   // second-line text
}

struct LarkButton: ButtonStyle {
    var strong = true
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 16)
            .background(strong ? Color.lark : Color.velvet, in: Capsule())
            .foregroundStyle(strong ? Color.night : .white)
            .opacity(c.isPressed ? 0.75 : 1)
    }
}

extension View {
    func nightBackground() -> some View { background(Color.night.ignoresSafeArea()) }
}

/// An empty place, with the sofa bird and one thing to do about it.
struct EmptyPlace<Action: View>: View {
    let title: String
    let text: String
    @ViewBuilder var action: Action
    var body: some View {
        VStack(spacing: 14) {
            Image("SofaBird").resizable().scaledToFit().frame(width: 170).accessibilityHidden(true)
            Text(title).font(.title3.weight(.semibold))
            Text(text).font(.subheadline).foregroundStyle(Color.quiet).multilineTextAlignment(.center)
            action.padding(.top, 6)
        }
        .frame(maxWidth: 320)
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}
extension EmptyPlace where Action == EmptyView {
    init(title: String, text: String) { self.init(title: title, text: text) { EmptyView() } }
}
