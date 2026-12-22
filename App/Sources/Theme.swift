import SwiftUI

/// Sofalark's colours come from its mark: a yellow lark in sunglasses on a green couch, with a coral beak.
extension Color {
    static let night = Color(red: 0.027, green: 0.102, blue: 0.094)   // behind everything
    static let velvet = Color(red: 0.059, green: 0.373, blue: 0.314)  // raised surfaces that matter
    static let panel = Color(red: 0.051, green: 0.188, blue: 0.169)   // rows, posters without a picture
    static let lark = Color(red: 1.000, green: 0.761, blue: 0.122)    // what can be tapped or is on now
    static let beak = Color(red: 1.000, green: 0.416, blue: 0.259)    // live, warnings
    static let quiet = Color(red: 0.651, green: 0.784, blue: 0.745)   // second-line text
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

/// An empty place, with the lark and one thing to do about it.
struct EmptyPlace<Action: View>: View {
    let title: String
    let text: String
    @ViewBuilder var action: Action
    var body: some View {
        VStack(spacing: 14) {
            Image("Lark").resizable().scaledToFit().frame(width: 130).accessibilityHidden(true)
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
