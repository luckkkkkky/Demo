import SnapKit
import SwiftUI
import UIKit

final class ConversationViewController: UIViewController {
    private let viewModel: ConversationViewModel
    private let translationHostController: TranslationSessionHostController

    private var state: ConversationViewState?
    private var keyboardBottomInset: CGFloat = 0

    private let headerCardView = UIView().then {
        $0.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.08)
        $0.layer.cornerRadius = 24
    }

    private let titleLabel = UILabel().then {
        $0.text = "本地翻译"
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
    }

    private let offlinePackButton = UIButton(type: .system).then {
        $0.configuration = .tinted()
        $0.configuration?.title = "离线包"
        $0.configuration?.cornerStyle = .capsule
    }

    private let modelSummaryLabel = UILabel().then {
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
        $0.text = "还没有会话内容。\n输入一句话，或者点击麦克风开始面对面翻译。"
        $0.textAlignment = .center
        $0.numberOfLines = 0
        $0.font = .preferredFont(forTextStyle: .body)
        $0.textColor = .secondaryLabel
    }

    private let composerView = ComposerView()
    private var composerBottomConstraint: Constraint?

    init(viewModel: ConversationViewModel, translationService: OfflineTranslationService) {
        self.viewModel = viewModel
        translationHostController = TranslationSessionHostController(translationService: translationService)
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
        navigationItem.title = "本地翻译"
        view.accessibilityIdentifier = "localTranslation.screen"
        targetLanguageButton.accessibilityIdentifier = "localTranslation.targetLanguage"
        offlinePackButton.accessibilityIdentifier = "localTranslation.offlinePack"
        modelSummaryLabel.accessibilityIdentifier = "localTranslation.modelSummary"
        tableView.accessibilityIdentifier = "localTranslation.messages"
        emptyStateLabel.accessibilityIdentifier = "localTranslation.emptyState"

        view.addSubview(headerCardView)
        headerCardView.addSubview(titleLabel)
        headerCardView.addSubview(subtitleLabel)
        headerCardView.addSubview(targetLanguageButton)
        headerCardView.addSubview(offlinePackButton)
        headerCardView.addSubview(modelSummaryLabel)
        view.addSubview(tableView)
        view.addSubview(emptyStateLabel)
        view.addSubview(composerView)
        addChild(translationHostController)
        view.addSubview(translationHostController.view)
        translationHostController.didMove(toParent: self)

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

        offlinePackButton.snp.makeConstraints { make in
            make.centerY.equalTo(targetLanguageButton)
            make.leading.equalTo(targetLanguageButton.snp.trailing).offset(10)
        }

        modelSummaryLabel.snp.makeConstraints { make in
            make.top.equalTo(targetLanguageButton.snp.bottom).offset(14)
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

        translationHostController.view.snp.makeConstraints { make in
            make.top.leading.equalToSuperview()
            make.width.height.equalTo(1)
        }

        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(ConversationMessageCell.self, forCellReuseIdentifier: ConversationMessageCell.reuseIdentifier)

        targetLanguageButton.addTarget(self, action: #selector(targetLanguageTapped), for: .touchUpInside)
        offlinePackButton.addTarget(self, action: #selector(offlinePackTapped), for: .touchUpInside)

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
            self.composerView.update(isRecording: state.isRecording, isBusy: state.isBusy, canInteract: true)
        }

        composerView.configureAccessibility(prefix: "localComposer")
    }

    private func bindViewModel() {
        viewModel.onStateChange = { [weak self] state in
            self?.render(state)
        }

        viewModel.onUserMessage = { [weak self] message in
            self?.showToast(message)
        }
    }

    private func render(_ state: ConversationViewState) {
        self.state = state

        subtitleLabel.text = state.statusText
        subtitleLabel.textColor = state.statusText.contains("下载中") || state.statusText.contains("无网络")
            ? .systemOrange
            : .secondaryLabel
        targetLanguageButton.configuration?.title = "目标语言 · \(state.targetLanguage.displayName)"
        modelSummaryLabel.text = state.modelSummary
        emptyStateLabel.isHidden = !state.messages.isEmpty
        composerView.update(isRecording: state.isRecording, isBusy: state.isBusy, canInteract: true)
        tableView.reloadData()
        scrollToBottomIfNeeded()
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

    @objc private func offlinePackTapped() {
        guard let state else {
            return
        }

        let alert = UIAlertController(
            title: "离线模型管理",
            message: "选择一种语言，下载它的语音离线包，以及到当前目标语言的翻译包。",
            preferredStyle: .actionSheet
        )

        for summary in state.packSummaries {
            alert.addAction(UIAlertAction(title: summary.summaryText, style: .default) { [weak self] _ in
                self?.viewModel.downloadAssets(for: summary.language)
            })
        }

        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        configurePopover(for: alert, sourceView: offlinePackButton)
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

extension ConversationViewController: UITableViewDataSource, UITableViewDelegate {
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

extension ConversationViewController: ConversationMessageCellDelegate {
    func conversationMessageCellDidTapRetry(_ cell: ConversationMessageCell, messageID: UUID) {
        viewModel.retryMessage(id: messageID)
    }
}
