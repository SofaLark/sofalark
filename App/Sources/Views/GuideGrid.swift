import SofalarkCore
import SwiftUI
import UIKit

/// Channels down, time across, as satellite receivers show it: the next two days of all channels, moved with a finger.
struct GuideGrid<First: View>: View {
    @EnvironmentObject var model: AppModel
    let all: [Entry]
    let group: String
    let now: Date
    /// Stands before the buttons that jump to a time.
    @ViewBuilder var first: First
    @State private var jump = GridBox.Jump()
    @State private var chosen: Chosen?
    /// Only channels with a guide. A group where most have none, sports say, is shown whole all the same: it would be nearly empty.
    @AppStorage("guide.only") private var only = false
    @State private var channels: [Entry] = []
    @State private var whole = false
    @State private var place = GridPlace()
    struct Chosen: Identifiable { let id = UUID(); let entry: Entry; let programme: Programme }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                first
                Button { only.toggle() } label: {
                    Image(systemName: only ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle").font(.title3)
                        .foregroundStyle(only ? Color.lark : Color.white).frame(width: 44, height: 44).background(Color.panel, in: Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Only with a guide").accessibilityAddTraits(only ? .isSelected : [])
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        go("Now", nil)
                        if let t = at(0, 20), t > now { go("Tonight", t) }
                        go("Tomorrow", at(1, 8))
                    }
                    .padding(.trailing, 16)
                }
            }
            .padding(.leading, 16).padding(.vertical, 6)
            if only, !whole { Text("Only channels with a guide.").font(.footnote).foregroundStyle(Color.quiet).padding(.bottom, 6) }
            if whole { Text("Most channels in this group have no guide, so all of them show.").font(.footnote).foregroundStyle(Color.quiet).padding(.horizontal, 16).padding(.bottom, 6) }
            if channels.isEmpty, only, !all.isEmpty { Text("No channel here has a guide.").foregroundStyle(Color.quiet).padding(20) }
            GridBox(channels: channels, group: group, place: place, now: now, jump: jump, stamp: model.guideStamp, busy: model.loading || model.readingGuide, model: model) { chosen = Chosen(entry: $0, programme: $1) }
        }
        .task(id: Wanted(only: only, guide: only ? model.guide.programmes.count : 0, filled: only ? model.filled : 0, all: all)) { await sift() }
        .task(id: all) {
            let l = all, p = place
            await model.fill(l, everything: group.isEmpty) { p.top.flatMap { t in l.firstIndex { $0.id == t } } ?? 0 }
        }
        .sheet(item: $chosen) { AboutProgramme(entry: $0.entry, programme: $0.programme) }
    }

    private struct Wanted: Equatable { let only: Bool, guide: Int, filled: Int, all: [Entry] }
    private func sift() async {
        let l = all, g = model.guide, told = Set(model.asked.filter { !$0.value.isEmpty }.keys)
        guard only, !g.isEmpty else { channels = l; whole = false; return }
        let some = await Task.detached(operation: { l.filter { told.contains($0.id) || !g.list($0).isEmpty } }).value
        guard !Task.isCancelled else { return }
        whole = !group.isEmpty && some.count * 2 < l.count
        channels = whole ? l : some
    }
    private func at(_ days: Int, _ hour: Int) -> Date? {
        let c = Calendar.current
        return c.date(byAdding: .day, value: days, to: now).flatMap { c.date(bySettingHour: hour, minute: 0, second: 0, of: $0) }
    }
    private func go(_ name: String, _ to: Date?) -> some View {
        Button { jump = GridBox.Jump(count: jump.count + 1, to: to) } label: { Chip(name: name, on: false) }.buttonStyle(.plain)
    }
}

private func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
private func dayName(_ d: Date) -> String {
    Calendar.current.isDateInToday(d) ? "Today" : Calendar.current.isDateInTomorrow(d) ? "Tomorrow" : d.formatted(.dateTime.weekday(.wide))
}

/// One programme: what it is about, and the way to its channel.
private struct AboutProgramme: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let entry: Entry
    let programme: Programme
    @State private var day = false

    var body: some View {
        let on = programme.start <= Date() && programme.end > Date()
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(programme.title).font(.title2.weight(.bold))
                Text("\(entry.title), " + (on ? "on now until \(clock(programme.end))" : "\(dayName(programme.start)) \(clock(programme.start)) to \(clock(programme.end))")).font(.subheadline.weight(.medium)).foregroundStyle(Color.lark)
                if let t = programme.text { Text(t).font(.subheadline).foregroundStyle(Color.quiet) }
                Button(on ? "Watch" : "Watch \(entry.title) now") {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { model.play(entry) }
                }
                .buttonStyle(LarkButton(strong: on)).padding(.top, 8)
                Button("Everything on \(entry.title)") { day = true }.frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(24)
        }
        .background(Color.panel.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .sheet(isPresented: $day) { DayGuide(entry: entry) }
    }
}

// MARK: the grid. Only what is in sight exists: a source can have thousands of channels.

private enum Size {
    static let name: CGFloat = 96, row: CGFloat = 62, hour: CGFloat = 30, minute: CGFloat = 3.5
    static let half: TimeInterval = 1800, all: TimeInterval = 48 * 3600
    static func x(_ t: TimeInterval) -> CGFloat { CGFloat(t / 60) * minute }
}

/// The channel at the top of what is in sight.
final class GridPlace { var top: String? }

struct GridBox: UIViewRepresentable {
    struct Jump: Equatable { var count = 0; var to: Date? }
    let channels: [Entry]
    let group: String
    let place: GridPlace
    let now: Date
    let jump: Jump
    let stamp: Int
    let busy: Bool
    let model: AppModel
    let choose: (Entry, Programme) -> Void

    func makeCoordinator() -> GridKeeper { GridKeeper(self) }
    func makeUIView(context: Context) -> UICollectionView { context.coordinator.make() }
    func updateUIView(_ v: UICollectionView, context: Context) { context.coordinator.update(self, v) }
}

@MainActor
final class GridKeeper: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
    private var box: GridBox
    private let layout = GridLayout()
    private var lists: [String: [Programme]] = [:]
    private var from = Date()
    private var ids: [String] = []

    init(_ b: GridBox) { box = b; super.init(); layout.keeper = self; take(b) }

    fileprivate func make() -> UICollectionView {
        let v = UICollectionView(frame: .zero, collectionViewLayout: layout)
        v.backgroundColor = .clear
        v.dataSource = self; v.delegate = self
        v.isDirectionalLockEnabled = true
        v.contentInsetAdjustmentBehavior = .never
        v.showsHorizontalScrollIndicator = false
        v.maximumContentSizeCategory = .extraLarge // the rows have one height
        v.accessibilityIdentifier = "guide grid"
        v.register(ProgrammeCell.self, forCellWithReuseIdentifier: "p")
        v.register(NameView.self, forSupplementaryViewOfKind: GridLayout.name, withReuseIdentifier: "v")
        v.register(HourView.self, forSupplementaryViewOfKind: GridLayout.hour, withReuseIdentifier: "v")
        v.register(HourView.self, forSupplementaryViewOfKind: GridLayout.corner, withReuseIdentifier: "v")
        v.register(EmptyRow.self, forSupplementaryViewOfKind: GridLayout.empty, withReuseIdentifier: "v")
        layout.register(NowLine.self, forDecorationViewOfKind: GridLayout.line)
        let r = UIRefreshControl()
        r.tintColor = UIColor(Color.lark)
        r.addAction(UIAction { [weak self, weak r] _ in
            self?.box.model.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { r?.endRefreshing() }
        }, for: .valueChanged)
        v.refreshControl = r
        return v
    }

    private func take(_ b: GridBox) {
        box = b
        ids = b.channels.map(\.id)
        let t = b.now.timeIntervalSince1970
        from = Date(timeIntervalSince1970: t - t.truncatingRemainder(dividingBy: Size.half))
        lists = [:]
    }

    func update(_ b: GridBox, _ v: UICollectionView) {
        let old = box, before = from, same = b.stamp == old.stamp && b.busy == old.busy && b.channels == box.channels
        if same, b.now == old.now { box = b } else {
            take(b)
            // The clock went on by half an hour: whoever looks at a later time keeps looking at it.
            if from != before, v.contentOffset.x > 1 { v.contentOffset.x = max(0, v.contentOffset.x - Size.x(from.timeIntervalSince(before))) }
            v.reloadData()
            if !same, b.channels.map(\.id) != old.channels.map(\.id) {
                // More channels turned out to have a guide: whoever looks at some keeps looking at them.
                let row = max(0, Int(v.contentOffset.y / Size.row)), rest = v.contentOffset.y - CGFloat(row) * Size.row
                if b.group == old.group, v.contentOffset.y > 1, row < old.channels.count, let r = b.channels.firstIndex(where: { $0.id == old.channels[row].id }) { v.contentOffset.y = CGFloat(r) * Size.row + rest }
                else { v.contentOffset.y = 0 }
                see(v)
            }
        }
        if b.jump != old.jump {
            let x = b.jump.to.map { Size.x($0.timeIntervalSince(from)) } ?? 0
            v.setContentOffset(CGPoint(x: min(max(0, x), max(0, layout.collectionViewContentSize.width - v.bounds.width)), y: v.contentOffset.y), animated: true)
        }
    }

    // For the layout.
    var rows: Int { box.channels.count }
    var nowX: CGFloat { Size.x(box.now.timeIntervalSince(from)) }
    func list(_ row: Int) -> [Programme] {
        let e = box.channels[row]
        if let l = lists[e.id] { return l }
        let own = box.model.listed(e), end = from.addingTimeInterval(Size.all)
        let l = own.filter { $0.end > from && $0.start < end }
        lists[e.id] = l
        return l
    }
    func span(_ p: Programme) -> (CGFloat, CGFloat) { (max(0, Size.x(p.start.timeIntervalSince(from))), Size.x(min(p.end.timeIntervalSince(from), Size.all))) }

    // MARK: data

    func numberOfSections(in v: UICollectionView) -> Int { rows }
    func collectionView(_ v: UICollectionView, numberOfItemsInSection s: Int) -> Int { list(s).count }
    func collectionView(_ v: UICollectionView, cellForItemAt i: IndexPath) -> UICollectionViewCell {
        let c = v.dequeueReusableCell(withReuseIdentifier: "p", for: i) as! ProgrammeCell
        c.show(list(i.section)[i.item], now: box.now)
        return c
    }
    func collectionView(_ v: UICollectionView, viewForSupplementaryElementOfKind kind: String, at i: IndexPath) -> UICollectionReusableView {
        let w = v.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "v", for: i)
        switch w {
        case let n as NameView: n.show(box.channels[i.section], box.channels, box.model)
            // What the guide file ends too early for is asked for alone as well.
            let e = box.channels[i.section], m = box.model
            if !box.busy, m.mayAsk(e) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak n] in if n?.window != nil { m.ask(e) } } }
        case let h as HourView:
            let first = Int(max(0, v.contentOffset.x) / Size.x(Size.half))
            h.show(kind == GridLayout.corner ? dayName(from.addingTimeInterval(Double(first) * Size.half)) : clock(from.addingTimeInterval(Double(i.item) * Size.half)), strong: kind == GridLayout.corner)
        case let e as EmptyRow:
            let c = box.channels[i.section], model = box.model
            e.show(box.busy ? "Getting the guide…" : "No channel information", title: c.title.count > 14 ? c.title : nil) { [weak self] in model.play(c, among: self?.box.channels ?? []) }
            // Asked for alone, once somebody stays on it.
            if !box.busy, model.mayAsk(c) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak e] in if e?.window != nil { model.ask(c) } }
            }
        default: break
        }
        return w
    }
    func collectionView(_ v: UICollectionView, didSelectItemAt i: IndexPath) {
        v.deselectItem(at: i, animated: false)
        box.choose(box.channels[i.section], list(i.section)[i.item])
    }
    private func see(_ v: UIScrollView) { let r = Int(max(0, v.contentOffset.y) / Size.row); box.place.top = r < box.channels.count ? box.channels[r].id : nil }
    func scrollViewDidScroll(_ s: UIScrollView) {
        see(s)
        guard let v = s as? UICollectionView, let c = v.supplementaryView(forElementKind: GridLayout.corner, at: IndexPath(item: 0, section: 0)) as? HourView else { return }
        c.show(dayName(from.addingTimeInterval(TimeInterval(max(0, s.contentOffset.x) / Size.minute) * 60)), strong: true)
    }
}

private final class ProgrammePlace: UICollectionViewLayoutAttributes {
    /// How much of it is hidden behind the names: its words begin after that.
    var covered: CGFloat = 0
    override func copy(with zone: NSZone? = nil) -> Any { let c = super.copy(with: zone) as! ProgrammePlace; c.covered = covered; return c }
    override func isEqual(_ o: Any?) -> Bool { (o as? ProgrammePlace)?.covered == covered && super.isEqual(o) }
}

/// Names stay at the left, hours at the top.
private final class GridLayout: UICollectionViewLayout {
    static let name = "name", hour = "hour", corner = "corner", empty = "empty", line = "line"
    weak var keeper: GridKeeper?
    override class var layoutAttributesClass: AnyClass { ProgrammePlace.self }
    override func shouldInvalidateLayout(forBoundsChange b: CGRect) -> Bool { true }
    private var rows: Int { keeper?.rows ?? 0 }
    override var collectionViewContentSize: CGSize { CGSize(width: Size.name + Size.x(Size.all), height: Size.hour + CGFloat(rows) * Size.row + 12) }
    /// The left and top edge of what is in sight. Pulled down to refresh, the hours go along.
    private var edge: CGPoint { let o = collectionView?.contentOffset ?? .zero; return CGPoint(x: max(0, o.x), y: max(0, o.y)) }

    override func layoutAttributesForElements(in r: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard rows > 0, let v = collectionView else { return [] }
        var out: [UICollectionViewLayoutAttributes] = []
        let first = max(0, Int((r.minY - Size.hour) / Size.row)), last = min(rows - 1, Int((r.maxY - Size.hour) / Size.row))
        if first <= last { for s in first...last {
            if let a = layoutAttributesForSupplementaryView(ofKind: Self.name, at: IndexPath(item: 0, section: s)) { out.append(a) }
            let spans = keeper.map { k in k.list(s).map { k.span($0) } } ?? []
            if spans.isEmpty { if let a = layoutAttributesForSupplementaryView(ofKind: Self.empty, at: IndexPath(item: 0, section: s)) { out.append(a) } }
            for (i, p) in spans.enumerated() where p.1 + Size.name > r.minX && p.0 + Size.name < r.maxX { out.append(place(i, s, p)) }
        } }
        let step = Size.x(Size.half), a = max(0, Int((edge.x) / step)), b = min(Int(Size.all / Size.half) - 1, Int((edge.x + v.bounds.width) / step))
        if a <= b { for i in a...b { if let h = layoutAttributesForSupplementaryView(ofKind: Self.hour, at: IndexPath(item: i, section: 0)) { out.append(h) } } }
        if let c = layoutAttributesForSupplementaryView(ofKind: Self.corner, at: IndexPath(item: 0, section: 0)) { out.append(c) }
        if let l = layoutAttributesForDecorationView(ofKind: Self.line, at: IndexPath(item: 0, section: 0)) { out.append(l) }
        return out
    }
    private func top(_ s: Int) -> CGFloat { Size.hour + CGFloat(s) * Size.row }
    private func place(_ i: Int, _ s: Int, _ p: (CGFloat, CGFloat)) -> ProgrammePlace {
        let a = ProgrammePlace(forCellWith: IndexPath(item: i, section: s))
        a.frame = CGRect(x: Size.name + p.0, y: top(s), width: max(1, p.1 - p.0 - 2), height: Size.row - 2)
        a.covered = min(max(0, edge.x - p.0), max(0, a.frame.width - 24))
        return a
    }
    override func layoutAttributesForItem(at i: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard let k = keeper, i.section < k.rows, i.item < k.list(i.section).count else { return nil }
        return place(i.item, i.section, k.span(k.list(i.section)[i.item]))
    }
    override func layoutAttributesForSupplementaryView(ofKind kind: String, at i: IndexPath) -> UICollectionViewLayoutAttributes? {
        let a = ProgrammePlace(forSupplementaryViewOfKind: kind, with: i), e = edge
        switch kind {
        case Self.name: a.frame = CGRect(x: e.x, y: top(i.section), width: Size.name, height: Size.row - 2); a.zIndex = 10
        case Self.empty: a.frame = CGRect(x: e.x + Size.name, y: top(i.section), width: max(1, (collectionView?.bounds.width ?? 0) - Size.name - 2), height: Size.row - 2); a.zIndex = 1
        case Self.hour: a.frame = CGRect(x: Size.name + CGFloat(i.item) * Size.x(Size.half), y: e.y, width: Size.x(Size.half), height: Size.hour); a.zIndex = 20
        default: a.frame = CGRect(x: e.x, y: e.y, width: Size.name, height: Size.hour); a.zIndex = 30
        }
        return a
    }
    override func layoutAttributesForDecorationView(ofKind kind: String, at i: IndexPath) -> UICollectionViewLayoutAttributes? {
        let a = ProgrammePlace(forDecorationViewOfKind: kind, with: i)
        a.frame = CGRect(x: Size.name + (keeper?.nowX ?? 0) - 1, y: edge.y, width: 2, height: collectionView?.bounds.height ?? 0)
        a.zIndex = 5
        return a
    }
}

// MARK: what it is made of

private final class ProgrammeCell: UICollectionViewCell {
    private let title = UILabel(), time = UILabel()
    private var left: NSLayoutConstraint!
    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 6; contentView.clipsToBounds = true
        title.font = .systemFont(ofSize: 13, weight: .semibold); title.textColor = .white; title.numberOfLines = 2
        time.font = .systemFont(ofSize: 11); time.textColor = UIColor(Color.quiet)
        let s = UIStackView(arrangedSubviews: [title, time])
        s.axis = .vertical; s.spacing = 2; s.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(s)
        left = s.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 8)
        let right = s.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6)
        right.priority = .defaultHigh // a programme of a few minutes is narrower than its margins
        NSLayoutConstraint.activate([left, right, s.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)])
        isAccessibilityElement = true; accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { nil }
    func show(_ p: Programme, now: Date) {
        title.text = p.title; time.text = clock(p.start)
        contentView.backgroundColor = UIColor(p.start <= now && p.end > now ? Color.velvet : Color.panel)
        accessibilityLabel = "\(p.title), \(clock(p.start)) to \(clock(p.end))"
    }
    override func apply(_ a: UICollectionViewLayoutAttributes) {
        super.apply(a)
        left.constant = 8 + ((a as? ProgrammePlace)?.covered ?? 0)
    }
    override var isHighlighted: Bool { didSet { contentView.alpha = isHighlighted ? 0.6 : 1 } }
}

private struct NameBox: View {
    @EnvironmentObject var model: AppModel
    let entry: Entry, among: [Entry]
    var body: some View {
        Button { model.play(entry, among: among) } label: {
            VStack(spacing: 3) {
                Picture(address: entry.art, size: 52, fill: false, fallback: entry.number.map(String.init) ?? String(entry.title.prefix(2))).frame(width: 52, height: 32)
                    .overlay(alignment: .topTrailing) { if model.isFavourite(entry) { Image(systemName: "heart.fill").font(.system(size: 10)).foregroundStyle(Color.lark).offset(x: 10) } }
                Text(entry.title).font(.system(size: 11, weight: .semibold)).lineLimit(1).foregroundStyle(.white)
            }
            .padding(.horizontal, 6)
            .frame(width: Size.name, height: Size.row - 2)
            .background(Color.night)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.title).accessibilityHint("Plays the channel")
        .contextMenu { FavouriteButton(entry: entry) }
    }
}
private final class NameView: UICollectionReusableView {
    private var inner: (UIView & UIContentView)?
    func show(_ e: Entry, _ among: [Entry], _ model: AppModel) {
        let c = UIHostingConfiguration { NameBox(entry: e, among: among).id(e.id).environmentObject(model) }.margins(.all, 0)
        if let i = inner { i.configuration = c; return }
        let i = c.makeContentView()
        i.frame = bounds; i.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(i); inner = i
    }
}

private final class HourView: UICollectionReusableView {
    private let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(Color.night)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.adjustsFontSizeToFitWidth = true; label.minimumScaleFactor = 0.7
        addSubview(label)
        NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8), label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2), label.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }
    required init?(coder: NSCoder) { nil }
    func show(_ t: String, strong: Bool) {
        if label.text != t { label.text = t }
        label.font = .systemFont(ofSize: 13, weight: strong ? .bold : .regular)
        label.textColor = UIColor(strong ? Color.lark : Color.quiet)
    }
}

private final class EmptyRow: UICollectionReusableView {
    private let button = UIButton(type: .system)
    private var tap: (() -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        button.frame = bounds; button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        button.contentHorizontalAlignment = .leading
        button.layer.cornerRadius = 6; button.clipsToBounds = true
        button.backgroundColor = UIColor(Color.panel.opacity(0.5))
        button.addAction(UIAction { [weak self] _ in self?.tap?() }, for: .touchUpInside)
        addSubview(button)
    }
    required init?(coder: NSCoder) { nil }
    /// In sports groups the channel's name is the match that is on, and too long for the column of names.
    func show(_ t: String, title: String?, tap: @escaping () -> Void) {
        self.tap = tap
        var c = UIButton.Configuration.plain()
        let small = AttributedString(t, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor(Color.quiet)]))
        if let n = title {
            c.attributedTitle = AttributedString(n, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: UIColor.white]))
            c.attributedSubtitle = small; c.titleAlignment = .leading
        } else { c.attributedTitle = small }
        c.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 6)
        button.configuration = c
    }
}

private final class NowLine: UICollectionReusableView {
    override init(frame: CGRect) { super.init(frame: frame); backgroundColor = UIColor(Color.beak.opacity(0.6)); isUserInteractionEnabled = false }
    required init?(coder: NSCoder) { nil }
}
