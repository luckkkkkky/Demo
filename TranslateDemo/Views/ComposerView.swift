import SnapKit
import UIKit

final class ComposerView: UIView, UITextViewDelegate {
    private enum Layout {
        static let minTextHeight: CGFloat = 84
        static let maxTextHeight: CGFloat = 148
    }

    var onSendTapped: ((String) -> Void)?
    var onMicTapped: (() -> Void)?
    var onTextChanged: ((String) -> Void)?
    private var canInteract = true
    private var textViewHeightConstraint: Constraint?

    private let containerView = UIView().then {
        $0.backgroundColor = .secondarySystemBackground
        $0.layer.cornerRadius = 18
    }

    private let textView = UITextView().then {
        $0.font = .preferredFont(forTextStyle: .body)
        $0.backgroundColor = .clear
        $0.textContainerInset = UIEdgeInsets(top: 12, left: 4, bottom: 12, right: 4)
        $0.isScrollEnabled = false
    }

    private let placeholderLabel = UILabel().then {
        $0.text = "输入文字，或点击麦克风录音"
        $0.font = .preferredFont(forTextStyle: .body)
        $0.textColor = .placeholderText
        $0.numberOfLines = 0
    }

    private let sendButton = UIButton(type: .system).then {
        $0.configuration = .filled()
        $0.configuration?.title = "发送"
        $0.configuration?.cornerStyle = .capsule
    }

    private let micButton = UIButton(type: .system).then {
        $0.configuration = .tinted()
        $0.configuration?.title = "语音"
        $0.configuration?.cornerStyle = .capsule
        $0.setImage(UIImage(systemName: "mic.fill"), for: .normal)
        $0.tintColor = .systemOrange
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configureAccessibility(prefix: String) {
        textView.accessibilityIdentifier = "\(prefix).input"
        sendButton.accessibilityIdentifier = "\(prefix).send"
        micButton.accessibilityIdentifier = "\(prefix).mic"
        placeholderLabel.accessibilityIdentifier = "\(prefix).placeholder"
    }

    func clearText() {
        textView.text = ""
        refreshPlaceholder()
        updateTextViewHeight()
        onTextChanged?("")
    }

    func update(isRecording: Bool, isBusy: Bool, canInteract: Bool = true) {
        self.canInteract = canInteract
        micButton.configuration?.title = isRecording ? "停止" : "语音"
        micButton.configuration?.baseBackgroundColor = isRecording ? .systemRed.withAlphaComponent(0.15) : .systemOrange.withAlphaComponent(0.12)
        micButton.tintColor = isRecording ? .systemRed : .systemOrange
        sendButton.isEnabled = canInteract && !isBusy && !textView.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        micButton.isEnabled = canInteract && !isBusy
        textView.isEditable = canInteract && !isBusy
        textView.isSelectable = canInteract
        alpha = canInteract ? 1.0 : 0.78
        updateTextViewHeight()
    }

    private func setupViews() {
        backgroundColor = .systemBackground
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)

        addSubview(containerView)
        containerView.addSubview(textView)
        containerView.addSubview(placeholderLabel)
        addSubview(sendButton)
        addSubview(micButton)

        containerView.snp.makeConstraints { make in
            make.leading.top.bottom.equalToSuperview()
            make.trailing.equalTo(sendButton.snp.leading).offset(-12)
        }

        sendButton.snp.makeConstraints { make in
            make.centerY.equalTo(containerView)
            make.trailing.equalTo(micButton.snp.leading).offset(-8)
            make.width.equalTo(64)
        }

        micButton.snp.makeConstraints { make in
            make.centerY.equalTo(containerView)
            make.trailing.equalToSuperview()
            make.width.equalTo(72)
        }

        textView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
            textViewHeightConstraint = make.height.equalTo(Layout.minTextHeight).constraint
        }

        placeholderLabel.snp.makeConstraints { make in
            make.leading.equalTo(textView).offset(10)
            make.top.equalTo(textView).offset(12)
            make.trailing.lessThanOrEqualTo(textView).offset(-10)
        }

        textView.delegate = self
        sendButton.addTarget(self, action: #selector(sendTapped), for: .touchUpInside)
        micButton.addTarget(self, action: #selector(micTapped), for: .touchUpInside)

        refreshPlaceholder()
        updateTextViewHeight()
    }

    @objc private func sendTapped() {
        let text = textView.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return
        }
        onSendTapped?(text)
    }

    @objc private func micTapped() {
        onMicTapped?()
    }

    func textViewDidChange(_ textView: UITextView) {
        refreshPlaceholder()
        updateTextViewHeight()
        onTextChanged?(textView.text)
    }

    private func refreshPlaceholder() {
        placeholderLabel.isHidden = !textView.text.isEmpty
        sendButton.isEnabled = canInteract && !textView.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateTextViewHeight()
    }

    private func updateTextViewHeight() {
        let availableWidth = max(textView.bounds.width, bounds.width - 96)
        guard availableWidth > 0 else {
            return
        }

        let fittedHeight = textView.sizeThatFits(
            CGSize(width: availableWidth, height: CGFloat.greatestFiniteMagnitude)
        ).height
        let clampedHeight = min(max(ceil(fittedHeight), Layout.minTextHeight), Layout.maxTextHeight)
        textViewHeightConstraint?.update(offset: clampedHeight)
        textView.isScrollEnabled = fittedHeight > Layout.maxTextHeight
    }
}
