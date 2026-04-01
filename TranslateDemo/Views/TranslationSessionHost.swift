import SwiftUI
import Translation
import _Translation_SwiftUI

@available(iOS 18.0, *)
struct TranslationSessionHostView: View {
    @ObservedObject var translationService: OfflineTranslationService

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .translationTask(translationService.configuration) { session in
                await translationService.performPendingOperation(using: session)
            }
            .onAppear {
                translationService.setHostAttached(true)
            }
            .onDisappear {
                translationService.setHostAttached(false)
            }
    }
}

@MainActor
final class TranslationSessionHostController: UIHostingController<TranslationSessionHostView> {
    init(translationService: OfflineTranslationService) {
        super.init(rootView: TranslationSessionHostView(translationService: translationService))
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }

    @objc required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
