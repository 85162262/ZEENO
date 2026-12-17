//
//  CarPlayPreviewController.swift
//  JiheDrive
//
//  2.1.38：CarPlay 画面全屏页。手机上直接看车机画面，点按画面等于摸车机屏。
//

import UIKit

final class CarPlayPreviewController: UIViewController {
    private let receiver: NativeReceiver
    private let preview = CarPlayPreviewView()
    private lazy var pump = CarPlayPreviewPump(view: preview, receiver: receiver)

    private let closeButton = UIButton(type: .system)
    private let rotateButton = UIButton(type: .system)
    private let marketButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let hintLabel = UILabel()
    private var marketTitleTimer: Timer?
    private weak var topGradient: CAGradientLayer?
    /// 全屏页自己的方向状态：进页面默认锁横屏（CarPlay 是 1024×600 的横画面，
    /// 竖屏只能留两条大黑边），点右上角按钮可以在横屏 / 跟随手机之间切换。
    private var landscapeLocked = true

    /// 应用市场开合，交给外层（ReceiverViewController）执行。
    var onToggleMarket: (() -> Void)?
    /// 全屏页关掉后回调，外层据此恢复卡片上的画面。
    var onClose: (() -> Void)?

    init(receiver: NativeReceiver) {
        self.receiver = receiver
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var prefersStatusBarHidden: Bool { true }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        landscapeLocked ? .landscape : .allButUpsideDown
    }

    override var shouldAutorotate: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupPreview()
        setupOverlay()
    }

    private func setupPreview() {
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.onTouch = { [weak self] x, y, down in
            guard let self else { return }
            // 2.1.40：应用市场画面由 App 自己绘制，点按按界面几何命中。
            if AppScreenHost.shared.isActive {
                if down { _ = AppScreenHost.shared.handleTouchOnMain(x: x, y: y) }
                return
            }
            self.receiver.sendTouch(x: x, y: y, down: down)
        }
        view.addSubview(preview)
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            preview.topAnchor.constraint(equalTo: view.topAnchor),
            preview.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        pump.onStallChanged = { [weak self] stalled in
            self?.preview.placeholderText = stalled ? "等待 CarPlay 画面…" : nil
        }
    }

    private func setupOverlay() {
        titleLabel.text = "CarPlay 画面"
        titleLabel.textColor = .white
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)

        var closeConfig = UIButton.Configuration.filled()
        closeConfig.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))
        closeConfig.baseBackgroundColor = UIColor.white.withAlphaComponent(0.18)
        closeConfig.baseForegroundColor = .white
        closeConfig.cornerStyle = .capsule
        closeConfig.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 9)
        closeButton.configuration = closeConfig
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)

        var rotateConfig = UIButton.Configuration.filled()
        rotateConfig.image = UIImage(systemName: "rectangle.landscape.rotate")
            ?? UIImage(systemName: "arrow.up.left.and.arrow.down.right")
        rotateConfig.baseBackgroundColor = UIColor.white.withAlphaComponent(0.18)
        rotateConfig.baseForegroundColor = .white
        rotateConfig.cornerStyle = .capsule
        rotateConfig.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 9)
        rotateButton.configuration = rotateConfig
        rotateButton.addTarget(self, action: #selector(toggleOrientation), for: .touchUpInside)
        rotateButton.accessibilityLabel = "横屏 / 竖屏切换"

        var marketConfig = UIButton.Configuration.filled()
        marketConfig.title = "应用市场"
        marketConfig.image = UIImage(systemName: "square.grid.2x2.fill",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        marketConfig.imagePadding = 5
        marketConfig.baseBackgroundColor = UIColor.systemRed.withAlphaComponent(0.85)
        marketConfig.baseForegroundColor = .white
        marketConfig.cornerStyle = .capsule
        marketConfig.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        marketButton.configuration = marketConfig
        marketButton.addTarget(self, action: #selector(toggleMarket), for: .touchUpInside)

        hintLabel.text = "直接点按画面操作车机（触控已回传 CarPlay）"
        hintLabel.textColor = UIColor.white.withAlphaComponent(0.65)
        hintLabel.font = .systemFont(ofSize: 12, weight: .medium)
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 2

        let topBar = UIStackView(arrangedSubviews: [closeButton, titleLabel, rotateButton, marketButton])
        topBar.axis = .horizontal
        topBar.alignment = .center
        topBar.spacing = 10
        topBar.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        closeButton.setContentHuggingPriority(.required, for: .horizontal)
        rotateButton.setContentHuggingPriority(.required, for: .horizontal)
        marketButton.setContentHuggingPriority(.required, for: .horizontal)

        let gradient = CAGradientLayer()
        gradient.colors = [UIColor.black.withAlphaComponent(0.55).cgColor, UIColor.clear.cgColor]
        gradient.frame = CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 140)
        topGradient = gradient
        view.layer.addSublayer(gradient)

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)
        view.addSubview(hintLabel)
        NSLayoutConstraint.activate([
            topBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 14),
            topBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            closeButton.widthAnchor.constraint(equalToConstant: 34),
            closeButton.heightAnchor.constraint(equalToConstant: 34),
            rotateButton.widthAnchor.constraint(equalToConstant: 34),
            rotateButton.heightAnchor.constraint(equalToConstant: 34),
            hintLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            hintLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            hintLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10)
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topGradient?.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: view.safeAreaInsets.top + 96)
        CATransaction.commit()
        updateChromeForCurrentSize()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 进页面直接横过来：CarPlay 主屏是 1024×600，竖屏拿着看只有中间一条。
        applyOrientation(locked: landscapeLocked)
        receiver.setPreviewActive(true)
        pump.start()
        refreshMarketTitle()
        marketTitleTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshMarketTitle()
        }
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        marketTitleTimer?.invalidate()
        marketTitleTimer = nil
        pump.stop()
        preview.releaseTouch()
        receiver.setPreviewActive(false)
    }

    @objc private func close() {
        // 退出前把方向交回系统，否则整个 App 会卡在横屏。
        landscapeLocked = false
        applyOrientation(locked: false)
        dismiss(animated: true)
    }

    /// true = 锁横屏；false = 跟随手机（竖着就竖屏，横着就横屏）。
    @objc private func toggleOrientation() {
        landscapeLocked.toggle()
        applyOrientation(locked: landscapeLocked)
        updateChromeForCurrentSize()
    }

    private func applyOrientation(locked: Bool) {
        if #available(iOS 16.0, *) {
            setNeedsUpdateOfSupportedInterfaceOrientations()
            guard let scene = view.window?.windowScene else { return }
            let mask: UIInterfaceOrientationMask = locked ? .landscape : .allButUpsideDown
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                DiagnosticsLog.shared.append("carplay", "方向切换被拒绝：\(error.localizedDescription)", tone: 2)
            }
        } else {
            UIDevice.current.setValue(
                locked ? UIInterfaceOrientation.landscapeRight.rawValue : UIInterfaceOrientation.portrait.rawValue,
                forKey: "orientation"
            )
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }

    /// 横屏时把底部提示收掉，画面尽量满屏；竖屏再显示回来。
    private func updateChromeForCurrentSize() {
        let isLandscape = view.bounds.width > view.bounds.height
        hintLabel.isHidden = isLandscape
        titleLabel.text = landscapeLocked ? "CarPlay 画面 · 横屏" : "CarPlay 画面"
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onClose?()
    }

    @objc private func toggleMarket() {
        onToggleMarket?()
        preview.reset()
        refreshMarketTitle()
    }

    private func refreshMarketTitle() {
        marketButton.configuration?.title = AppScreenHost.shared.isActive ? "退出市场" : "应用市场"
    }
}
