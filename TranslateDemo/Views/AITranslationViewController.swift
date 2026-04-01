import SnapKit
import UIKit

final class AITranslationViewController: UIViewController {
    private let viewModel: AITranslationViewModel

    private var state: AITranslationViewState?
    private var keyboardBottomInset: CGFloat = 0

    private let headerCardView = UIView().then {
        $0.backgroundColor = UIColor.systemTeal.withAlphaComponent(0.10)
        $0.layer.cornerRadius = 24
    }

    private let titleLabel = UILabel().then {
        $0.text = "AI 翻译"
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
        $0.configuration?.baseBackgroundColor = .systemTeal
    }

    private let modelInfoButton = UIButton(type: .system).then {
        $0.configuration = .tinted()
        $0.configuration?.title = "模型状态"
        $0.configuration?.cornerStyle = .capsule
    }

    private let modelSummaryLabel = UILabel().then {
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
        $0.text = "还没有 AI 翻译内容。\n输入一句话，或点击麦克风交给 Qwen 离线模型翻译。"
        $0.textAlignment = .center
        $0.numberOfLines = 0
        $0.font = .preferredFont(forTextStyle: .body)
        $0.textColor = .secondaryLabel
    }

    private let composerView = ComposerView()
    private var composerBottomConstraint: Constraint?

    init(viewModel: AITranslationViewModel) {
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
        navigationItem.title = "AI 翻译"
        view.accessibilityIdentifier = "aiTranslation.screen"
        targetLanguageButton.accessibilityIdentifier = "aiTranslation.targetLanguage"
        modelInfoButton.accessibilityIdentifier = "aiTranslation.modelAction"
        modelSummaryLabel.accessibilityIdentifier = "aiTranslation.modelSummary"
        runtimeHeadlineLabel.accessibilityIdentifier = "aiTranslation.runtimeHeadline"
        runtimeDetailLabel.accessibilityIdentifier = "aiTranslation.runtimeDetail"
        tableView.accessibilityIdentifier = "aiTranslation.messages"
        tableView.isAccessibilityElement = true
        emptyStateLabel.accessibilityIdentifier = "aiTranslation.emptyState"

        view.addSubview(headerCardView)
        headerCardView.addSubview(titleLabel)
        headerCardView.addSubview(subtitleLabel)
        headerCardView.addSubview(targetLanguageButton)
        headerCardView.addSubview(modelInfoButton)
        headerCardView.addSubview(modelSummaryLabel)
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

        modelInfoButton.snp.makeConstraints { make in
            make.centerY.equalTo(targetLanguageButton)
            make.leading.equalTo(targetLanguageButton.snp.trailing).offset(10)
        }

        modelSummaryLabel.snp.makeConstraints { make in
            make.top.equalTo(targetLanguageButton.snp.bottom).offset(14)
            make.leading.trailing.equalTo(titleLabel)
        }

        runtimeHeadlineLabel.snp.makeConstraints { make in
            make.top.equalTo(modelSummaryLabel.snp.bottom).offset(10)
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
        modelInfoButton.addTarget(self, action: #selector(modelInfoTapped), for: .touchUpInside)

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

        composerView.configureAccessibility(prefix: "aiComposer")
    }

    private func bindViewModel() {
        viewModel.onStateChange = { [weak self] state in
            self?.render(state)
        }

        viewModel.onUserMessage = { [weak self] message in
            self?.showToast(message)
        }
    }

    private func render(_ state: AITranslationViewState) {
        self.state = state

        subtitleLabel.text = state.statusText
        targetLanguageButton.configuration?.title = "目标语言 · \(state.targetLanguage.displayName)"
        if state.isPreparingModel {
            modelInfoButton.configuration?.title = "准备中"
        } else if state.needsModelPreparation {
            modelInfoButton.configuration?.title = "重新准备"
        } else if !state.canTranslate {
            modelInfoButton.configuration?.title = "运行限制"
        } else {
            modelInfoButton.configuration?.title = "模型状态"
        }
        modelSummaryLabel.text = state.modelSummary
        runtimeHeadlineLabel.text = state.runtimeHeadline
        runtimeHeadlineLabel.textColor = state.canTranslate ? .systemTeal : .systemOrange
        runtimeDetailLabel.text = state.runtimeDetail
        if state.isPreparingModel {
            emptyStateLabel.text = "正在自动准备 Qwen 离线模型。\n准备完成后即可开始 AI 翻译。"
        } else if state.needsModelPreparation {
            emptyStateLabel.text = "AI 模型还没有准备完成。\n应用会自动准备；如果失败，可以点“重新准备”。"
        } else if !state.canTranslate {
            emptyStateLabel.text = "当前调试包还不能执行 AI 翻译。\n请先查看运行限制，或切换到“本地翻译”页。"
        } else {
            emptyStateLabel.text = "还没有 AI 翻译内容。\n输入一句话，或点击麦克风交给 Qwen 离线模型翻译。"
        }
        emptyStateLabel.isHidden = !state.messages.isEmpty
        modelInfoButton.isEnabled = !state.isPreparingModel
        composerView.update(isRecording: state.isRecording, isBusy: state.isBusy, canInteract: state.canTranslate)
        view.accessibilityValue = automationValue(for: state)
        tableView.accessibilityValue = automationValue(for: state)
        tableView.reloadData()
        scrollToBottomIfNeeded()
    }

    private func automationValue(for state: AITranslationViewState) -> String {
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

    @objc private func modelInfoTapped() {
        guard let state else {
            return
        }

        if state.needsModelPreparation, !state.isPreparingModel {
            let alert = UIAlertController(title: "Qwen 离线模型", message: state.runtimeDetail, preferredStyle: .actionSheet)
            alert.addAction(UIAlertAction(title: "重新准备", style: .default) { [weak self] _ in
                self?.viewModel.retryPreparingModel()
            })
            alert.addAction(UIAlertAction(title: "查看状态", style: .default) { [weak self] _ in
                self?.presentModelStatusAlert()
            })
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            configurePopover(for: alert, sourceView: modelInfoButton)
            present(alert, animated: true)
            return
        }

        presentModelStatusAlert()
    }

    private func presentModelStatusAlert() {
        let info = viewModel.showModelInfo()
        let alert = UIAlertController(
            title: state?.modelSummary ?? info.modelName,
            message: "\(state?.runtimeHeadline ?? info.headline)\n\n\(state?.runtimeDetail ?? info.detail)",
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
            selector: #selector(handleKeyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
    }

    @objc private func handleKeyboardWillChangeFrame(_ notification: Notification) {
        guard
            let userInfo = notification.userInfo,
            let frameValue = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue,
            let duration = userInfo[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval
        else {
            return
        }

        let endFrame = frameValue.cgRectValue
        let endFrameInView = view.convert(endFrame, from: nil)
        let overlap = max(view.bounds.maxY - endFrameInView.minY, 0) - view.safeAreaInsets.bottom
        keyboardBottomInset = max(overlap, 0)

        composerBottomConstraint?.update(offset: -keyboardBottomInset)

        UIView.animate(withDuration: duration) {
            self.view.layoutIfNeeded()
        }
    }

    private func showToast(_ message: String) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        present(alert, animated: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak alert] in
            alert?.dismiss(animated: true)
        }
    }
}

extension AITranslationViewController: UITableViewDataSource, UITableViewDelegate {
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
        let isLatest = indexPath.row == (state?.messages.count ?? 0) - 1
        cell.accessibilityIdentifier = isLatest ? "message.cell.latest" : "message.cell.\(indexPath.row)"
        cell.configure(with: message, accessibilitySuffix: isLatest ? "latest" : nil)
        return cell
    }
}

extension AITranslationViewController: ConversationMessageCellDelegate {
    func conversationMessageCellDidTapRetry(_ cell: ConversationMessageCell, messageID: UUID) {
        viewModel.retryMessage(id: messageID)
    }
}
