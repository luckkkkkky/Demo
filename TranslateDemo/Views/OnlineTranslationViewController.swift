import SnapKit
import UIKit

final class OnlineTranslationViewController: UIViewController {
    private let viewModel: OnlineTranslationViewModel

    private var state: OnlineTranslationViewState?
    private var keyboardBottomInset: CGFloat = 0

    private let headerCardView = UIView().then {
        $0.backgroundColor = UIColor.systemIndigo.withAlphaComponent(0.10)
        $0.layer.cornerRadius = 24
    }

    private let titleLabel = UILabel().then {
        $0.text = "在线翻译"
        $0.font = .systemFont(ofSize: 28, weight: .bold)
        $0.textColor = .label
    }

    private let subtitleLabel = UILabel().then {
        $0.font = .preferredFont(forTextStyle: .subheadline)
        $0.textColor = .secondaryLabel
        $0.numberOfLines = 0
    }

    private let targetLanguageButton = UIButton(type: .system).then {
        $0.configuration = .filled()
        $0.configuration?.cornerStyle = .capsule
        $0.configuration?.baseBackgroundColor = .systemIndigo
    }

    private let serviceInfoButton = UIButton(type: .system).then {
        $0.configuration = .tinted()
        $0.configuration?.title = "服务状态"
        $0.configuration?.cornerStyle = .capsule
    }

    private let providerSummaryLabel = UILabel().then {
        $0.font = .preferredFont(forTextStyle: .footnote)
        $0.textColor = .secondaryLabel
        $0.numberOfLines = 0
    }

    private let runtimeHeadlineLabel = UILabel().then {
        $0.font = .preferredFont(forTextStyle: .headline)
        $0.textColor = .label
        $0.numberOfLines = 0
    }

    private let runtimeDetailLabel = UILabel().then {
        $0.font = .preferredFont(forTextStyle: .footnote)
        $0.textColor = .secondaryLabel
        $0.numberOfLines = 0
    }

    private let tableView = UITableView(frame: .zero, style: .plain).then {
        $0.backgroundColor = .clear
        $0.separatorStyle = .none
        $0.showsVerticalScrollIndicator = false
        $0.keyboardDismissMode = .interactive
        $0.contentInset = UIEdgeInsets(top: 8, left: 0, bottom: 12, right: 0)
        $0.rowHeight = UITableView.automaticDimension
        $0.estimatedRowHeight = 196
    }

    private let emptyStateLabel = UILabel().then {
        $0.text = "还没有在线翻译内容。\n输入一句话，或点击麦克风交给 DeepSeek 在线翻译。"
        $0.textAlignment = .center
        $0.numberOfLines = 0
        $0.font = .preferredFont(forTextStyle: .body)
        $0.textColor = .secondaryLabel
    }

    private let composerView = ComposerView()
    private var composerBottomConstraint: Constraint?

    init(viewModel: OnlineTranslationViewModel) {
        self.viewModel = viewModel
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupViews()
        bindViewModel()
        bindKeyboard()
        viewModel.load()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupViews() {
        view.backgroundColor = .systemBackground
        navigationItem.title = "在线翻译"
        view.accessibilityIdentifier = "onlineTranslation.screen"
        targetLanguageButton.accessibilityIdentifier = "onlineTranslation.targetLanguage"
        serviceInfoButton.accessibilityIdentifier = "onlineTranslation.serviceAction"
        providerSummaryLabel.accessibilityIdentifier = "onlineTranslation.providerSummary"
        runtimeHeadlineLabel.accessibilityIdentifier = "onlineTranslation.runtimeHeadline"
        runtimeDetailLabel.accessibilityIdentifier = "onlineTranslation.runtimeDetail"
        tableView.accessibilityIdentifier = "onlineTranslation.messages"
        tableView.isAccessibilityElement = true
        emptyStateLabel.accessibilityIdentifier = "onlineTranslation.emptyState"

        view.addSubview(headerCardView)
        headerCardView.addSubview(titleLabel)
        headerCardView.addSubview(subtitleLabel)
        headerCardView.addSubview(targetLanguageButton)
        headerCardView.addSubview(serviceInfoButton)
        headerCardView.addSubview(providerSummaryLabel)
        headerCardView.addSubview(runtimeHeadlineLabel)
        headerCardView.addSubview(runtimeDetailLabel)
        view.addSubview(tableView)
        view.addSubview(emptyStateLabel)
        view.addSubview(composerView)

        headerCardView.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide).offset(12)
            make.leading.trailing.equalToSuperview().inset(16)
        }

        titleLabel.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview().inset(18)
        }

        subtitleLabel.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(8)
            make.leading.trailing.equalTo(titleLabel)
        }

        targetLanguageButton.snp.makeConstraints { make in
            make.top.equalTo(subtitleLabel.snp.bottom).offset(16)
            make.leading.equalTo(titleLabel)
        }

        serviceInfoButton.snp.makeConstraints { make in
            make.centerY.equalTo(targetLanguageButton)
            make.leading.equalTo(targetLanguageButton.snp.trailing).offset(10)
        }

        providerSummaryLabel.snp.makeConstraints { make in
            make.top.equalTo(targetLanguageButton.snp.bottom).offset(14)
            make.leading.trailing.equalTo(titleLabel)
        }

        runtimeHeadlineLabel.snp.makeConstraints { make in
            make.top.equalTo(providerSummaryLabel.snp.bottom).offset(10)
            make.leading.trailing.equalTo(titleLabel)
        }

        runtimeDetailLabel.snp.makeConstraints { make in
            make.top.equalTo(runtimeHeadlineLabel.snp.bottom).offset(6)
            make.leading.trailing.bottom.equalToSuperview().inset(18)
        }

        composerView.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview().inset(16)
            composerBottomConstraint = make.bottom.equalTo(view.safeAreaLayoutGuide).constraint
        }

        tableView.snp.makeConstraints { make in
            make.top.equalTo(headerCardView.snp.bottom).offset(12)
            make.leading.trailing.equalToSuperview()
            make.bottom.equalTo(composerView.snp.top).offset(-8)
        }

        emptyStateLabel.snp.makeConstraints { make in
            make.center.equalTo(tableView)
            make.leading.trailing.equalToSuperview().inset(48)
        }

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(ConversationMessageCell.self, forCellReuseIdentifier: ConversationMessageCell.reuseIdentifier)

        targetLanguageButton.addTarget(self, action: #selector(targetLanguageTapped), for: .touchUpInside)
        serviceInfoButton.addTarget(self, action: #selector(serviceInfoTapped), for: .touchUpInside)

        composerView.onSendTapped = { [weak self] text in
            self?.viewModel.sendText(text)
            self?.composerView.clearText()
        }

        composerView.onMicTapped = { [weak self] in
            self?.viewModel.toggleRecording()
        }

        composerView.onTextChanged = { [weak self] _ in
            guard let self, let state else {
                return
            }
            self.composerView.update(
                isRecording: state.isRecording,
                isBusy: state.isBusy,
                canInteract: state.canTranslate
            )
        }

        composerView.configureAccessibility(prefix: "onlineComposer")
    }

    private func bindViewModel() {
        viewModel.onStateChange = { [weak self] state in
            self?.render(state)
        }

        viewModel.onUserMessage = { [weak self] message in
            self?.showToast(message)
        }
    }

    private func render(_ state: OnlineTranslationViewState) {
        self.state = state

        subtitleLabel.text = state.statusText
        targetLanguageButton.configuration?.title = "目标语言 · \(state.targetLanguage.displayName)"
        serviceInfoButton.configuration?.title = state.canTranslate ? "服务状态" : "配置状态"
        providerSummaryLabel.text = state.providerSummary
        runtimeHeadlineLabel.text = state.runtimeHeadline
        runtimeHeadlineLabel.textColor = state.canTranslate ? .systemIndigo : .systemOrange
        runtimeDetailLabel.text = state.runtimeDetail

        if state.needsAPIKey {
            emptyStateLabel.text = "还没有配置 DeepSeek API Key。\n配置完成后即可开始在线翻译。"
        } else if !state.canTranslate {
            emptyStateLabel.text = "当前在线翻译暂时不可用。\n请先查看服务状态。"
        } else {
            emptyStateLabel.text = "还没有在线翻译内容。\n输入一句话，或点击麦克风交给 DeepSeek 在线翻译。"
        }

        emptyStateLabel.isHidden = !state.messages.isEmpty
        composerView.update(isRecording: state.isRecording, isBusy: state.isBusy, canInteract: state.canTranslate)
        view.accessibilityValue = automationValue(for: state)
        tableView.accessibilityValue = automationValue(for: state)
        tableView.reloadData()
        scrollToBottomIfNeeded()
    }

    private func automationValue(for state: OnlineTranslationViewState) -> String {
        let latestMessage = state.messages.last
        let latestTranslation = latestMessage?.translatedText.replacingOccurrences(of: "|", with: "/") ?? ""
        let latestError = latestMessage?.errorMessage?.replacingOccurrences(of: "|", with: "/") ?? ""
        let latestState = latestMessage?.state.rawValue ?? "none"
        let retryAvailable = latestMessage?.state == .failed ? 1 : 0
        return "count=\(state.messages.count)|state=\(latestState)|translation=\(latestTranslation)|error=\(latestError)|retry=\(retryAvailable)"
    }

    private func scrollToBottomIfNeeded() {
        guard let messageCount = state?.messages.count, messageCount > 0 else {
            return
        }

        let lastIndexPath = IndexPath(row: messageCount - 1, section: 0)
        tableView.scrollToRow(at: lastIndexPath, at: .bottom, animated: true)
    }

    @objc private func targetLanguageTapped() {
        let alert = UIAlertController(title: "切换目标语言", message: nil, preferredStyle: .actionSheet)

        for language in AppLanguage.allCases {
            alert.addAction(UIAlertAction(title: language.displayName, style: .default) { [weak self] _ in
                self?.viewModel.selectTargetLanguage(language)
            })
        }

        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        configurePopover(for: alert, sourceView: targetLanguageButton)
        present(alert, animated: true)
    }

    @objc private func serviceInfoTapped() {
        let info = viewModel.showServiceInfo()
        let alert = UIAlertController(
            title: info.headline,
            message: "\(info.providerName) · \(info.modelName)\n\n\(info.detail)",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "知道了", style: .default))
        present(alert, animated: true)
    }

    private func configurePopover(for alert: UIAlertController, sourceView: UIView) {
        if let popover = alert.popoverPresentationController {
            popover.sourceView = sourceView
            popover.sourceRect = sourceView.bounds
        }
    }

    private func bindKeyboard() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboard(notification:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
    }

    @objc private func handleKeyboard(notification: Notification) {
        guard
            let userInfo = notification.userInfo,
            let endFrame = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
            let duration = userInfo[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double,
            let curveRawValue = userInfo[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt
        else {
            return
        }

        let keyboardEndFrame = view.convert(endFrame, from: view.window)
        let overlap = max(0, view.bounds.maxY - keyboardEndFrame.minY - view.safeAreaInsets.bottom)
        keyboardBottomInset = overlap
        composerBottomConstraint?.update(offset: -overlap)

        UIView.animate(
            withDuration: duration,
            delay: 0,
            options: UIView.AnimationOptions(rawValue: curveRawValue << 16),
            animations: { self.view.layoutIfNeeded() }
        )
    }

    private func showToast(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        present(alert, animated: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak alert] in
            alert?.dismiss(animated: true)
        }
    }
}

extension OnlineTranslationViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        state?.messages.count ?? 0
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard
            let cell = tableView.dequeueReusableCell(
                withIdentifier: ConversationMessageCell.reuseIdentifier,
                for: indexPath
            ) as? ConversationMessageCell,
            let message = state?.messages[indexPath.row]
        else {
            return UITableViewCell()
        }

        cell.delegate = self
        cell.configure(with: message, accessibilitySuffix: "online.\(indexPath.row)")
        return cell
    }
}

extension OnlineTranslationViewController: ConversationMessageCellDelegate {
    func conversationMessageCellDidTapRetry(_ cell: ConversationMessageCell, messageID: UUID) {
        viewModel.retryMessage(id: messageID)
    }
}
