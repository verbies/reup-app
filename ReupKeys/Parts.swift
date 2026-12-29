import UIKit

/// A button that reacts the moment it is touched.
final class Key: UIButton {
    private var act: (() -> Void)?
    private var timer: Timer?
    private var fill = UIColor.clear

    convenience init(_ title: String? = nil, icon: String? = nil, label: String? = nil, size: CGFloat = 16, onDown: Bool = false, act: @escaping () -> Void) {
        self.init(type: .custom)
        self.act = act
        if let title { setTitle(title, for: .normal) }
        if let icon { setImage(UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .semibold)), for: .normal) }
        accessibilityLabel = label ?? title
        titleLabel?.font = .systemFont(ofSize: size, weight: .semibold)
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.7
        layer.cornerRadius = 9
        layer.cornerCurve = .continuous
        addTarget(self, action: #selector(fire), for: onDown ? .touchDown : .touchUpInside)
    }

    func paint(_ bg: UIColor, _ fg: UIColor) {
        fill = bg
        backgroundColor = bg
        tintColor = fg
        setTitleColor(fg, for: .normal)
    }

    /// Keeps going while held, like delete does.
    func repeats() {
        addTarget(self, action: #selector(hold), for: .touchDown)
        addTarget(self, action: #selector(letGo), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    }

    @objc private func fire() { act?() }
    @objc private func hold() { again(after: 0.4) }
    private func again(after t: Double) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(timeInterval: t, target: self, selector: #selector(tick), userInfo: nil, repeats: false)
    }
    @objc private func tick() {
        act?()
        again(after: 0.07)
    }
    @objc private func letGo() { timer?.invalidate(); timer = nil }

    override func willMove(toWindow w: UIWindow?) {
        super.willMove(toWindow: w)
        if w == nil { letGo() }
    }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.55 : 1 } }
}

final class Bubble: UICollectionViewCell {
    let back = UIImageView()
    let name = UILabel()
    let peek = UILabel()
    let pencil = UIImageView(image: UIImage(systemName: "pencil.circle.fill"))
    var inset = UIEdgeInsets.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        name.numberOfLines = 2
        name.font = .systemFont(ofSize: 13.5, weight: .bold)
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.8
        peek.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        for v in [back, name, peek, pencil] { contentView.addSubview(v) }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        back.frame = contentView.bounds
        let r = contentView.bounds.inset(by: inset), p: CGFloat = peek.isHidden ? 0 : 14
        let h = min(r.height - p, name.sizeThatFits(CGSize(width: r.width, height: .greatestFiniteMagnitude)).height)
        let y = r.minY + (r.height - h - p) / 2
        name.frame = CGRect(x: r.minX, y: y, width: r.width, height: h)
        peek.frame = CGRect(x: r.minX, y: y + h + 1, width: r.width, height: 13)
        pencil.frame = CGRect(x: contentView.bounds.maxX - 20, y: 0, width: 20, height: 20)
    }

    /// Down at once, back with a small spring.
    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            if isHighlighted {
                contentView.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
                contentView.alpha = 0.7
            } else {
                UIView.animate(withDuration: 0.16, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                    self.contentView.transform = .identity
                    self.contentView.alpha = 1
                }
            }
        }
    }
}

final class QuickList: UICollectionView {
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}
final class QuickScroll: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool { !(view is UISlider) }
}

/// A small set of letters for naming an item, because a keyboard can't bring up another keyboard.
final class Letters: UIView {
    var type: ((String) -> Void)?
    var back: (() -> Void)?
    private var caps = true { didSet { relabel() } }
    private var nums = false { didSet { build() } }
    private var keys: [(Key, String)] = []
    private let rows = UIStackView()
    private let pal: Pal

    init(_ p: Pal) {
        pal = p
        super.init(frame: .zero)
        rows.axis = .vertical
        rows.spacing = 5
        rows.distribution = .fillEqually
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        NSLayoutConstraint.activate([rows.topAnchor.constraint(equalTo: topAnchor), rows.bottomAnchor.constraint(equalTo: bottomAnchor), rows.leadingAnchor.constraint(equalTo: leadingAnchor), rows.trailingAnchor.constraint(equalTo: trailingAnchor)])
        build()
    }
    required init?(coder: NSCoder) { nil }

    private func relabel() { for (k, s) in keys { k.setTitle(caps ? s.uppercased() : s, for: .normal) } }

    private func build() {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        keys = []
        let lines = nums ? ["1234567890", "-/:()$&@\"", ".,?!'#%+"] : ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
        for (n, l) in lines.enumerated() {
            let r = UIStackView()
            r.spacing = 4
            r.distribution = .fillEqually
            for ch in l.map(String.init) {
                let k = Key(ch, size: 18, onDown: true) { [weak self] in
                    guard let self else { return }
                    self.type?(self.caps && !self.nums ? ch.uppercased() : ch)
                    if self.caps { self.caps = false }
                }
                k.paint(pal.card, pal.ink)
                if !nums { keys.append((k, ch)) }
                r.addArrangedSubview(k)
            }
            if n == 2 {
                let shift = Key(icon: "shift", label: "Shift", onDown: true) { [weak self] in self?.caps.toggle() }
                shift.paint(pal.line, pal.ink)
                if !nums { r.insertArrangedSubview(shift, at: 0) }
                let del = Key(icon: "delete.left", label: "Delete", onDown: true) { [weak self] in self?.back?() }
                del.paint(pal.line, pal.ink)
                del.repeats()
                r.addArrangedSubview(del)
            }
            rows.addArrangedSubview(r)
        }
        let r = UIStackView()
        r.spacing = 4
        let swap = Key(nums ? "ABC" : "123", size: 15) { [weak self] in self?.nums.toggle() }
        swap.paint(pal.line, pal.ink)
        swap.widthAnchor.constraint(equalToConstant: 64).isActive = true
        let space = Key("space", size: 15, onDown: true) { [weak self] in
            self?.type?(" ")
            if self?.nums == false { self?.caps = true }
        }
        space.paint(pal.card, pal.ink)
        r.addArrangedSubview(swap)
        r.addArrangedSubview(space)
        rows.addArrangedSubview(r)
        relabel()
    }
}
