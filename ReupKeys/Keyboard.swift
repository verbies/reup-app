import UIKit

/// The Reup keyboard: your saved texts as bubbles, three in a row. A tap types the whole text exactly as it was pasted.
final class Keyboard: UIInputViewController, UICollectionViewDataSource, UICollectionViewDelegate, UICollectionViewDelegateFlowLayout {
    private enum Page { case items, settings, edit }
    private var kit = KeySet()
    private var pal = Pal("midnight")
    private var page = Page.items
    private var pencils = false

    private let pattern = UIView()
    private let top = UIStackView()
    private let main = UIView()
    private let bottom = UIStackView()
    private var list: QuickList!
    private let empty = UILabel()
    private var tall: NSLayoutConstraint?
    private var above: NSLayoutConstraint!
    private var low: NSLayoutConstraint!
    private var picture: (key: String, image: UIImage)?
    private let tap = UIImpactFeedbackGenerator(style: .light)
    private let lift = UIImpactFeedbackGenerator(style: .medium)

    // The item being added or changed.
    private var draft = KeySet.Item()
    private var isNew = false
    private let nameLine = UILabel()
    private let textBox = UITextView()

    // MARK: storage

    private let disk = DispatchQueue(label: "reup.keys")
    private var waiting: DispatchWorkItem?
    private static let file: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("keys.json")
    }()

    private func restore() {
        if let k = KeySet.read(try? String(contentsOf: Self.file, encoding: .utf8)) { kit = k }
        if let v = KeyVault.read(), v.at > kit.at { take(v) }
    }

    /// A newer copy, from the app, the clipboard or a file.
    private func take(_ o: KeySet) {
        if o.only == "look" { kit.wear(o) } else { kit = o }
        kit.at = max(o.at, kit.at)
        kit.by = "keys"
        kit.only = ""
        write()
    }

    private func save(later: Bool = false) {
        kit.at = Date().timeIntervalSince1970 * 1000
        kit.by = "keys"
        kit.only = ""
        waiting?.cancel()
        if !later { write(); return }
        let w = DispatchWorkItem { [weak self] in self?.write() }
        waiting = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    private func write() {
        waiting?.cancel()
        waiting = nil
        let s = kit, u = Self.file
        disk.async {
            try? s.json.write(to: u, atomically: true, encoding: .utf8)
            KeyVault.write(s)
        }
    }

    // MARK: life

    override func viewDidLoad() {
        super.viewDidLoad()
        restore()
        view.clipsToBounds = true
        let l = UICollectionViewFlowLayout()
        l.minimumInteritemSpacing = 7
        l.minimumLineSpacing = 7
        l.sectionInset = UIEdgeInsets(top: 4, left: 8, bottom: 8, right: 8)
        list = QuickList(frame: .zero, collectionViewLayout: l)
        list.backgroundColor = .clear
        list.delaysContentTouches = false
        list.alwaysBounceVertical = true
        list.showsVerticalScrollIndicator = false
        list.register(Bubble.self, forCellWithReuseIdentifier: "b")
        list.dataSource = self
        list.delegate = self
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(drag))
        hold.minimumPressDuration = 0.25
        list.addGestureRecognizer(hold)
        empty.numberOfLines = 0
        empty.textAlignment = .center
        empty.font = .systemFont(ofSize: 15, weight: .medium)
        empty.text = "Copy a description, then tap + to keep it here."

        top.spacing = 6
        bottom.spacing = 6
        for v in [pattern, top, main, bottom] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        above = main.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -4)
        low = main.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            pattern.topAnchor.constraint(equalTo: view.topAnchor), pattern.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pattern.leadingAnchor.constraint(equalTo: view.leadingAnchor), pattern.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            top.topAnchor.constraint(equalTo: view.topAnchor, constant: 6), top.heightAnchor.constraint(equalToConstant: 36),
            top.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 8), top.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -8),
            main.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 4), above,
            main.leadingAnchor.constraint(equalTo: g.leadingAnchor), main.trailingAnchor.constraint(equalTo: g.trailingAnchor),
            bottom.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 8), bottom.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -8),
            bottom.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6), bottom.heightAnchor.constraint(equalToConstant: 40),
        ])
        let h = view.heightAnchor.constraint(equalToConstant: 330)
        h.priority = UILayoutPriority(999)
        h.isActive = true
        tall = h
        paint()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let v = KeyVault.read()
        if let v, v.at > kit.at { take(v); paint() } else { bars() }
        if v == nil { write() }
        if kit.buzz { tap.prepare() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        size()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if waiting != nil { write() }
    }

    override func viewWillTransition(to s: CGSize, with c: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: s, with: c)
        c.animate(alongsideTransition: { _ in
            self.size()
            self.list.collectionViewLayout.invalidateLayout()
        }, completion: { _ in self.list.reloadData() })
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if picture?.key != pictureKey { list.collectionViewLayout.invalidateLayout(); list.reloadData() }
    }

    /// Tall enough for a few rows, but never most of the screen.
    private func size() {
        let s = view.window?.windowScene?.screen.bounds.height ?? 700
        tall?.constant = min(340, max(page == .edit ? 300 : 230, s * 0.46))
    }

    // MARK: look

    private func paint() {
        pal = Pal(kit.theme)
        overrideUserInterfaceStyle = pal.light ? .light : .dark
        view.backgroundColor = pal.bg
        pattern.backgroundColor = Draw.pattern(kit.pat, pal, kit.go)
        empty.textColor = pal.mute
        picture = nil
        bars()
        show()
    }

    private func bars() {
        for s in [top, bottom] { s.arrangedSubviews.forEach { $0.removeFromSuperview() } }
        func add(_ k: Key, to s: UIStackView, _ w: CGFloat? = nil, on: Bool = false, quiet: Bool = false) {
            k.paint(on ? pal.btn : quiet ? .clear : pal.card, on ? pal.on : pal.ink)
            if let w { k.widthAnchor.constraint(equalToConstant: w).isActive = true }
            s.addArrangedSubview(k)
        }
        if page == .edit {
            add(Key("Cancel") { [weak self] in self?.go(.items) }, to: top, 78)
            top.addArrangedSubview(UIView())
            if !isNew { add(Key("Delete") { [weak self] in self?.remove() }, to: top, 78) }
            add(Key("Save") { [weak self] in self?.keep() }, to: top, 78, on: true)
        } else {
            add(Key("Items") { [weak self] in self?.go(.items) }, to: top, 74, on: page == .items)
            add(Key("Settings") { [weak self] in self?.go(.settings) }, to: top, 88, on: page == .settings)
            top.addArrangedSubview(UIView())
            if page == .items {
                add(Key(icon: "pencil", label: "Edit items") { [weak self] in
                    guard let self else { return }
                    self.pencils.toggle()
                    self.bars()
                    self.list.reloadData()
                }, to: top, 44, on: pencils)
                add(Key(icon: "plus", label: "Add an item", size: 18) { [weak self] in self?.edit(nil) }, to: top, 52, on: true)
            }
        }
        // Naming needs the whole height for its letters.
        let wide = page == .edit
        bottom.isHidden = wide
        (wide ? above : low).isActive = false
        (wide ? low : above).isActive = true
        size()
        if wide { return }
        if needsInputModeSwitchKey {
            let globe = Key(icon: "globe", label: "Next keyboard") {}
            globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
            add(globe, to: bottom, 46)
        }
        let space = Key("space", size: 15, onDown: true) { [weak self] in self?.textDocumentProxy.insertText(" ") }
        add(space, to: bottom)
        let del = Key(icon: "delete.left", label: "Delete", onDown: true) { [weak self] in self?.textDocumentProxy.deleteBackward() }
        del.repeats()
        add(del, to: bottom, 56)
        add(Key(icon: "return", label: "Return", onDown: true) { [weak self] in self?.textDocumentProxy.insertText("\n") }, to: bottom, 64)
    }

    private func go(_ p: Page) {
        page = p
        bars()
        show()
    }

    private func fill(_ v: UIView, _ e: UIEdgeInsets = .zero) {
        v.translatesAutoresizingMaskIntoConstraints = false
        main.addSubview(v)
        NSLayoutConstraint.activate([v.topAnchor.constraint(equalTo: main.topAnchor, constant: e.top), v.bottomAnchor.constraint(equalTo: main.bottomAnchor, constant: -e.bottom), v.leadingAnchor.constraint(equalTo: main.leadingAnchor, constant: e.left), v.trailingAnchor.constraint(equalTo: main.trailingAnchor, constant: -e.right)])
    }

    private func show() {
        main.subviews.forEach { $0.removeFromSuperview() }
        switch page {
        case .items:
            fill(list)
            fill(empty, UIEdgeInsets(top: 0, left: 40, bottom: 0, right: 40))
            empty.isUserInteractionEnabled = false
            empty.isHidden = !kit.items.isEmpty
            list.reloadData()
        case .settings: fill(settings())
        case .edit: fill(editor(), UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8))
        }
    }

    /// A short note over the keyboard. Goes away by itself.
    private func say(_ s: String) {
        let l = UILabel()
        l.text = s
        l.numberOfLines = 0
        l.textAlignment = .center
        l.font = .systemFont(ofSize: 14, weight: .semibold)
        l.textColor = pal.bg
        l.backgroundColor = pal.ink
        l.layer.cornerRadius = 12
        l.clipsToBounds = true
        let w = min(view.bounds.width - 40, 340), h = l.sizeThatFits(CGSize(width: w - 24, height: 200)).height + 18
        l.frame = CGRect(x: (view.bounds.width - w) / 2, y: view.bounds.height - h - 54, width: w, height: h)
        view.addSubview(l)
        UIAccessibility.post(notification: .announcement, argument: s)
        UIView.animate(withDuration: 0.25, delay: 2.6, options: [.allowUserInteraction]) { l.alpha = 0 } completion: { _ in l.removeFromSuperview() }
    }

    // MARK: bubbles

    private var cell: CGSize {
        let w = list.bounds.width > 0 ? list.bounds.width : max(view.bounds.width, 300)
        return CGSize(width: floor((w - 16 - 14) / 3), height: kit.tall ? 84 : 62)
    }
    private var pictureKey: String { "\(cell.width)x\(cell.height)" }
    private var image: UIImage {
        if let p = picture, p.key == pictureKey { return p.image }
        let i = Draw.bubble(kit.style, pal, kit.hl, cell)
        picture = (pictureKey, i)
        return i
    }

    func collectionView(_ c: UICollectionView, numberOfItemsInSection s: Int) -> Int { kit.items.count }
    func collectionView(_ c: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt i: IndexPath) -> CGSize { cell }

    func collectionView(_ c: UICollectionView, cellForItemAt i: IndexPath) -> UICollectionViewCell {
        let b = c.dequeueReusableCell(withReuseIdentifier: "b", for: i) as! Bubble, x = kit.items[i.item]
        let first = x.text.split(whereSeparator: \.isNewline).first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        b.back.image = image
        b.inset = Draw.inset(kit.style)
        b.name.text = x.name.isEmpty ? String(first.prefix(60)) : x.name
        b.name.numberOfLines = kit.tall ? 3 : 2
        b.name.textColor = pal.ink
        b.peek.text = x.name.isEmpty ? "\(x.text.count) letters" : String(first.prefix(40))
        b.peek.textColor = pal.ink.withAlphaComponent(0.72)
        b.peek.isHidden = !kit.peek
        b.pencil.isHidden = !pencils
        b.pencil.tintColor = pal.ink
        b.accessibilityLabel = b.name.text
        b.setNeedsLayout()
        return b
    }

    func collectionView(_ c: UICollectionView, didSelectItemAt i: IndexPath) {
        c.deselectItem(at: i, animated: false)
        guard kit.items.indices.contains(i.item) else { return }
        if pencils { edit(i.item); return }
        textDocumentProxy.insertText(kit.items[i.item].text)
        if kit.buzz { tap.impactOccurred(); tap.prepare() }
    }

    func collectionView(_ c: UICollectionView, canMoveItemAt i: IndexPath) -> Bool { true }
    func collectionView(_ c: UICollectionView, moveItemAt a: IndexPath, to b: IndexPath) {
        let x = kit.items.remove(at: a.item)
        kit.items.insert(x, at: b.item)
        save()
    }

    @objc private func drag(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: list)
        switch g.state {
        case .began:
            guard let i = list.indexPathForItem(at: p), list.beginInteractiveMovementForItem(at: i) else { return }
            if kit.buzz { lift.impactOccurred() }
            list.updateInteractiveMovementTargetPosition(p)
        case .changed: list.updateInteractiveMovementTargetPosition(p)
        case .ended: list.endInteractiveMovement()
        default: list.cancelInteractiveMovement()
        }
    }

    // MARK: adding and changing

    private func edit(_ n: Int?) {
        isNew = n == nil
        draft = n.map { kit.items[$0] } ?? KeySet.Item()
        if isNew {
            // Text you have selected wins, otherwise whatever you copied last.
            if let s = textDocumentProxy.selectedText, !s.isEmpty { draft.text = s } else if hasFullAccess, let s = UIPasteboard.general.string {
                if let k = KeySet.read(s) { offer(k); return }
                draft.text = s
            }
        }
        go(.edit)
    }

    private func editor() -> UIView {
        let col = UIStackView()
        col.axis = .vertical
        col.spacing = 6
        nameLine.font = .systemFont(ofSize: 17, weight: .semibold)
        nameLine.backgroundColor = pal.card
        nameLine.layer.cornerRadius = 9
        nameLine.clipsToBounds = true
        nameLine.heightAnchor.constraint(equalToConstant: 36).isActive = true
        naming()
        let row = UIStackView()
        row.spacing = 6
        textBox.isEditable = false
        textBox.isSelectable = false
        textBox.backgroundColor = pal.card
        textBox.textColor = pal.ink
        textBox.font = .systemFont(ofSize: 12)
        textBox.layer.cornerRadius = 9
        textBox.textContainerInset = UIEdgeInsets(top: 6, left: 5, bottom: 6, right: 5)
        textBox.text = draft.text.isEmpty ? "Copy the description, then tap Paste." : draft.text
        textBox.contentOffset = .zero
        let paste = Key(icon: "doc.on.clipboard", label: "Paste", size: 17) { [weak self] in self?.paste() }
        paste.setTitle(" Paste", for: .normal)
        paste.paint(pal.btn, pal.on)
        paste.widthAnchor.constraint(equalToConstant: 92).isActive = true
        row.addArrangedSubview(textBox)
        row.addArrangedSubview(paste)
        row.heightAnchor.constraint(equalToConstant: 58).isActive = true
        let abc = Letters(pal)
        abc.type = { [weak self] c in
            guard let self, self.draft.name.count < 60 else { return }
            self.draft.name += c
            self.naming()
        }
        abc.back = { [weak self] in
            guard let self, !self.draft.name.isEmpty else { return }
            self.draft.name.removeLast()
            self.naming()
        }
        col.addArrangedSubview(nameLine)
        col.addArrangedSubview(row)
        col.addArrangedSubview(abc)
        return col
    }

    private func naming() {
        let s = NSMutableAttributedString(string: "  ")
        if draft.name.isEmpty { s.append(NSAttributedString(string: "Name", attributes: [.foregroundColor: pal.mute])) } else { s.append(NSAttributedString(string: draft.name, attributes: [.foregroundColor: pal.ink])) }
        s.append(NSAttributedString(string: "|", attributes: [.foregroundColor: pal.ac, .font: UIFont.systemFont(ofSize: 19, weight: .light)]))
        nameLine.attributedText = s
        nameLine.lineBreakMode = .byTruncatingHead
        nameLine.accessibilityLabel = "Name, \(draft.name)"
    }

    private func paste() {
        guard hasFullAccess else { say("Turn on Allow Full Access for the Reup keyboard in iPhone Settings to paste. Or select text in the app and tap +."); return }
        guard let s = UIPasteboard.general.string, !s.isEmpty else { say("There's no text on the clipboard."); return }
        draft.text = s
        textBox.text = s
        textBox.contentOffset = .zero
    }

    private func keep() {
        guard !draft.text.isEmpty else { say("Paste the text first."); return }
        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
        if let i = kit.items.firstIndex(where: { $0.id == draft.id }) { kit.items[i] = draft } else { kit.items.append(draft) }
        save()
        pencils = false
        go(.items)
        if isNew, !kit.items.isEmpty { list.layoutIfNeeded(); list.scrollToItem(at: IndexPath(item: kit.items.count - 1, section: 0), at: .bottom, animated: false) }
    }

    private func remove() {
        ask("Delete this item?", "Delete") { [weak self] in
            guard let self else { return }
            self.kit.items.removeAll { $0.id == self.draft.id }
            self.save()
            self.go(.items)
        }
    }

    /// A yes or no question on top of the keyboard.
    private func ask(_ q: String, _ yes: String, _ act: @escaping () -> Void) {
        let cover = UIView(frame: view.bounds)
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.backgroundColor = pal.bg.withAlphaComponent(0.94)
        let l = UILabel()
        l.text = q
        l.numberOfLines = 0
        l.textAlignment = .center
        l.textColor = pal.ink
        l.font = .systemFont(ofSize: 17, weight: .semibold)
        let no = Key("Cancel") { [weak cover] in cover?.removeFromSuperview() }, ok = Key(yes) { [weak cover] in
            cover?.removeFromSuperview()
            act()
        }
        no.paint(pal.card, pal.ink)
        ok.paint(pal.btn, pal.on)
        let row = UIStackView(arrangedSubviews: [no, ok])
        row.spacing = 10
        row.distribution = .fillEqually
        row.heightAnchor.constraint(equalToConstant: 46).isActive = true
        let col = UIStackView(arrangedSubviews: [l, row])
        col.axis = .vertical
        col.spacing = 18
        col.translatesAutoresizingMaskIntoConstraints = false
        cover.addSubview(col)
        view.addSubview(cover)
        let w = col.widthAnchor.constraint(equalTo: cover.widthAnchor, constant: -40)
        w.priority = .defaultHigh
        NSLayoutConstraint.activate([col.centerXAnchor.constraint(equalTo: cover.centerXAnchor), col.centerYAnchor.constraint(equalTo: cover.centerYAnchor), w, col.widthAnchor.constraint(lessThanOrEqualToConstant: 360)])
    }

    private func offer(_ k: KeySet) {
        let n = k.items.count
        ask(k.only == "look" ? "Use the look you copied?" : "Load \(n) item\(n == 1 ? "" : "s") and settings? This replaces the \(kit.items.count) you have here.", "Load") { [weak self] in
            guard let self else { return }
            self.take(k)
            self.save()
            self.page = .items
            self.paint()
            self.say("Loaded")
        }
    }

    // MARK: settings

    private weak var scroll: UIScrollView?

    private func settings() -> UIView {
        let was = scroll?.contentOffset ?? .zero, s = QuickScroll()
        s.delaysContentTouches = false
        s.showsVerticalScrollIndicator = false
        s.alwaysBounceVertical = true
        let col = UIStackView()
        col.axis = .vertical
        col.spacing = 9
        col.translatesAutoresizingMaskIntoConstraints = false
        s.addSubview(col)
        NSLayoutConstraint.activate([
            col.topAnchor.constraint(equalTo: s.contentLayoutGuide.topAnchor, constant: 4), col.bottomAnchor.constraint(equalTo: s.contentLayoutGuide.bottomAnchor, constant: -14),
            col.leadingAnchor.constraint(equalTo: s.contentLayoutGuide.leadingAnchor, constant: 10), col.trailingAnchor.constraint(equalTo: s.contentLayoutGuide.trailingAnchor, constant: -10),
            col.widthAnchor.constraint(equalTo: s.frameLayoutGuide.widthAnchor, constant: -20),
        ])
        func title(_ t: String, _ v: String = "") -> UILabel {
            let l = UILabel(), r = UIStackView(), n = UILabel()
            l.text = t
            l.font = .systemFont(ofSize: 16, weight: .bold)
            l.textColor = pal.ink
            n.text = v
            n.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
            n.textColor = pal.mute
            n.textAlignment = .right
            r.addArrangedSubview(l)
            r.addArrangedSubview(n)
            if let last = col.arrangedSubviews.last { col.setCustomSpacing(18, after: last) }
            col.addArrangedSubview(r)
            return n
        }
        func grid(_ keys: [UIView], _ per: Int, _ h: CGFloat) {
            var n = 0
            while n < keys.count {
                let r = UIStackView()
                r.spacing = 7
                r.distribution = .fillEqually
                for i in n..<n + per { r.addArrangedSubview(i < keys.count ? keys[i] : UIView()) }
                r.heightAnchor.constraint(equalToConstant: h).isActive = true
                col.addArrangedSubview(r)
                n += per
            }
        }
        func slider(_ v: Double, _ max: Float, _ move: @escaping (Double) -> Void) {
            let x = UISlider()
            x.maximumValue = max
            x.value = Float(v)
            x.minimumTrackTintColor = pal.ac
            x.addAction(UIAction { [weak x] _ in if let x { move(Double(x.value)) } }, for: .valueChanged)
            col.addArrangedSubview(x)
        }
        func toggle(_ t: String, _ on: Bool, _ act: @escaping (Bool) -> Void) {
            let r = UIStackView(), l = UILabel(), w = UISwitch()
            l.text = t
            l.font = .systemFont(ofSize: 15, weight: .medium)
            l.textColor = pal.ink
            w.isOn = on
            w.onTintColor = pal.btn
            w.accessibilityLabel = t
            w.addAction(UIAction { [weak w] _ in if let w { act(w.isOn) } }, for: .valueChanged)
            r.alignment = .center
            r.addArrangedSubview(l)
            r.addArrangedSubview(w)
            col.addArrangedSubview(r)
        }
        func note(_ t: String) {
            let l = UILabel()
            l.text = t
            l.numberOfLines = 0
            l.font = .systemFont(ofSize: 13)
            l.textColor = pal.mute
            col.addArrangedSubview(l)
        }

        if !hasFullAccess { note("To add copied text, turn on Allow Full Access: iPhone Settings, Reup, Keyboards. Everything else works without it.") }
        _ = title("Theme")
        grid(Themes.all.map { t in
            let p = Pal(t.key), k = Key(t.name, size: 12) { [weak self] in
                guard let self else { return }
                self.kit.theme = t.key
                self.save()
                self.paint()
            }
            k.paint(p.bg, p.ink)
            k.layer.borderWidth = t.key == kit.theme ? 3 : 1.5
            k.layer.borderColor = (t.key == kit.theme ? pal.ink : p.ac).cgColor
            return k
        }, 5, 40)

        let go = title("Background", "\(Int(kit.go))%")
        grid(Draw.patterns.map { x in
            let k = Key(x.1, size: 13) { [weak self] in
                guard let self else { return }
                self.kit.pat = x.0
                self.save()
                self.paint()
            }
            k.paint(kit.pat == x.0 ? pal.btn : pal.card, kit.pat == x.0 ? pal.on : pal.ink)
            return k
        }, 4, 36)
        slider(kit.go, 60) { [weak self] v in
            guard let self else { return }
            self.kit.go = v.rounded()
            go.text = "\(Int(self.kit.go))%"
            self.pattern.backgroundColor = Draw.pattern(self.kit.pat, self.pal, self.kit.go)
            self.save(later: true)
        }

        let hl = title("Bubble style", "\(Int(kit.hl))%")
        let shot = CGSize(width: max(80, floor((max(view.bounds.width, 300) - 34) / 3)), height: 52)
        var looks: [(String, UIImageView)] = []
        grid(Draw.styles.map { x in
            let k = Key(x.1, size: 13) { [weak self] in
                guard let self else { return }
                self.kit.style = x.0
                self.save()
                self.paint()
            }
            let i = UIImageView(image: Draw.bubble(x.0, pal, kit.hl, shot))
            i.frame = CGRect(origin: .zero, size: shot)
            i.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            k.insertSubview(i, at: 0)
            k.paint(.clear, pal.ink)
            k.titleEdge(Draw.inset(x.0))
            if x.0 == kit.style {
                k.layer.borderWidth = 2.5
                k.layer.borderColor = pal.ink.cgColor
            }
            looks.append((x.0, i))
            return k
        }, 3, 52)
        slider(kit.hl, 100) { [weak self] v in
            guard let self else { return }
            self.kit.hl = v.rounded()
            hl.text = "\(Int(self.kit.hl))%"
            for (s, i) in looks { i.image = Draw.bubble(s, self.pal, self.kit.hl, shot) }
            self.picture = nil
            self.save(later: true)
        }

        _ = title("Bubbles")
        toggle("Show the start of the text", kit.peek) { [weak self] in self?.kit.peek = $0; self?.save() }
        toggle("Bigger bubbles", kit.tall) { [weak self] in self?.kit.tall = $0; self?.picture = nil; self?.save() }
        toggle("Vibrate on tap", kit.buzz) { [weak self] in self?.kit.buzz = $0; self?.save() }

        _ = title("Backup")
        let copy = Key("Copy everything") { [weak self] in
            guard let self else { return }
            guard self.hasFullAccess else { self.say("Allow Full Access is needed to use the clipboard."); return }
            UIPasteboard.general.string = self.kit.json
            self.say("Copied. In Reup, go to Settings, Keyboard to save it as a file.")
        }
        let load = Key("Load copied") { [weak self] in
            guard let self else { return }
            guard self.hasFullAccess else { self.say("Allow Full Access is needed to use the clipboard."); return }
            guard let k = KeySet.read(UIPasteboard.general.string) else { self.say("The clipboard has no Reup keyboard backup. In Reup, open Settings, Keyboard and tap Load a file first."); return }
            self.offer(k)
        }
        for k in [copy, load] { k.paint(pal.card, pal.ink) }
        grid([copy, load], 2, 42)
        DispatchQueue.main.async { [weak s] in
            guard let s else { return }
            s.layoutIfNeeded()
            s.contentOffset = CGPoint(x: 0, y: min(was.y, max(0, s.contentSize.height - s.bounds.height)))
        }
        scroll = s
        return s
    }
}

extension Key {
    /// Keeps the title inside a bubble's shape.
    func titleEdge(_ e: UIEdgeInsets) { contentEdgeInsets = e }
}
