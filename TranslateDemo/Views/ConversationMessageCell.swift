import SnapKit
import UIKit

protocol ConversationMessageCellDelegate: AnyObject {
    func conversationMessageCellDidTapRetry(_ cell: ConversationMessageCell, messageID: UUID)
}

final class ConversationMessageCell: UITableViewCell {
    static let reuseIdentifier = "ConversationMessageCell"

    weak var delegate: ConversationMessageCellDelegate?

    private var messageID: UUID?

    private let cardView = UIView().then {
        $0.backgroundColor = .secondarySystemBackground
        $0.layer.cornerRadius = 20
    }

    private let metaLabel = UILabel().then {
        $0.font = .preferredFont(forTextStyle: .caption1)
        $0.textColor = .secondaryLabel
        $0.numberOfLines = 0
    }

    private let sourceBadgeLabel = UILabel().then {
        $0.font = .preferredFont(forTextStyle: .caption1)
        $0.textColor = .systemBlue
    }

    private let sourceBubbleView = UIView().then {
        $0.backgroundColor = UIColor.systemGray6
        $0.layer.cornerRadius = 16
    }

    private let sourceTextLabel = UILabel().then {
        $0.font = .preferredFont(forTextStyle: .body)
        $0.textColor = .label
        $0.numberOfLines = 0
    }

    private let translationBadgeLabel = UILabel().then {
        $0.font = .preferredFont(forTextStyle: .caption1)
        $0.textColor = .systemGreen
    }

    private let translationBubbleView = UIView().then {
        $0.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.14)
        $0.layer.cornerRadius = 16
    }

    private let translationTextLabel = UILabel().then {
        $0.font = .preferredFont(forTextStyle: .title3)
        $0.adjustsFontForContentSizeCategory = true
        $0.textColor = .label
        $0.numberOfLines = 0
    }

    private let stateLabel = UILabel().then {
        $0.font = .preferredFont(forTextStyle: .footnote)
        $0.textColor = .secondaryLabel
        $0.numberOfLines = 0
    }

    private let retryButton = UIButton(type: .system).then {
        $0.configuration = .tinted()
        $0.configuration?.title = "重试"
        $0.configuration?.cornerStyle = .capsule
        $0.isHidden = true
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with message: ChatMessage, accessibilitySuffix: String? = nil) {
        messageID = message.id

        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm"

        metaLabel.text = "\(message.inputMode.displayName)输入 · \(formatter.string(from: message.createdAt))"
        sourceBadgeLabel.text = "原文 · \(message.sourceLanguage?.displayName ?? "自动识别中")"
        sourceTextLabel.text = message.sourceText
        translationBadgeLabel.text = "译文 · \(message.targetLanguage.displayName)"

        if message.state == .completed {
            translationTextLabel.text = message.translatedText
            stateLabel.text = nil
        } else {
            translationTextLabel.text = message.translatedText.isEmpty ? "…" : message.translatedText
            stateLabel.text = message.errorMessage ?? message.state.displayTitle
        }

        stateLabel.textColor = message.state == .failed ? .systemRed : .secondaryLabel
        retryButton.isHidden = message.state != .failed
        let suffix = accessibilitySuffix ?? message.id.uuidString
        retryButton.accessibilityIdentifier = "message.retry.\(suffix)"
        stateLabel.accessibilityIdentifier = "message.state.\(suffix)"
        translationTextLabel.accessibilityIdentifier = "message.translation.\(suffix)"
    }

    private func setupViews() {
        selectionStyle = .none
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        isAccessibilityElement = false
        contentView.isAccessibilityElement = false
        cardView.isAccessibilityElement = false
        sourceBubbleView.isAccessibilityElement = false
        translationBubbleView.isAccessibilityElement = false

        contentView.addSubview(cardView)
        cardView.addSubview(metaLabel)
        cardView.addSubview(sourceBadgeLabel)
        cardView.addSubview(sourceBubbleView)
        sourceBubbleView.addSubview(sourceTextLabel)
        cardView.addSubview(translationBadgeLabel)
        cardView.addSubview(translationBubbleView)
        translationBubbleView.addSubview(translationTextLabel)
        cardView.addSubview(stateLabel)
        cardView.addSubview(retryButton)

        metaLabel.isAccessibilityElement = true
        sourceBadgeLabel.isAccessibilityElement = true
        sourceTextLabel.isAccessibilityElement = true
        translationBadgeLabel.isAccessibilityElement = true
        translationTextLabel.isAccessibilityElement = true
        stateLabel.isAccessibilityElement = true
        retryButton.isAccessibilityElement = true
        accessibilityElements = [
            metaLabel as Any,
            sourceBadgeLabel as Any,
            sourceTextLabel as Any,
            translationBadgeLabel as Any,
            translationTextLabel as Any,
            stateLabel as Any,
            retryButton as Any
        ]

        cardView.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16))
        }

        metaLabel.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview().inset(16)
        }

        sourceBadgeLabel.snp.makeConstraints { make in
            make.top.equalTo(metaLabel.snp.bottom).offset(12)
            make.leading.trailing.equalTo(metaLabel)
        }

        sourceBubbleView.snp.makeConstraints { make in
            make.top.equalTo(sourceBadgeLabel.snp.bottom).offset(8)
            make.leading.trailing.equalTo(metaLabel)
        }

        sourceTextLabel.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(14)
        }

        translationBadgeLabel.snp.makeConstraints { make in
            make.top.equalTo(sourceBubbleView.snp.bottom).offset(14)
            make.leading.trailing.equalTo(metaLabel)
        }

        translationBubbleView.snp.makeConstraints { make in
            make.top.equalTo(translationBadgeLabel.snp.bottom).offset(8)
            make.leading.trailing.equalTo(metaLabel)
        }

        translationTextLabel.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(14)
        }

        stateLabel.snp.makeConstraints { make in
            make.top.equalTo(translationBubbleView.snp.bottom).offset(12)
            make.leading.equalTo(metaLabel)
            make.bottom.equalToSuperview().inset(16)
        }

        retryButton.snp.makeConstraints { make in
            make.centerY.equalTo(stateLabel)
            make.trailing.equalTo(metaLabel)
        }

        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)
    }

    @objc private func retryTapped() {
        guard let messageID else {
            return
        }
        delegate?.conversationMessageCellDidTapRetry(self, messageID: messageID)
    }
}
