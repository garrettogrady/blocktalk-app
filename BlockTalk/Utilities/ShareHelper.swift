import UIKit

enum ShareHelper {
    /// The public link for a post. blocktalk.nyc/p/<id> shows the post on the
    /// web (author hidden) and gives Messages its preview card; with universal
    /// links set up, it opens the post in the app instead.
    static func postURL(id: UUID) -> URL {
        URL(string: "https://blocktalk.nyc/p/\(id.uuidString.lowercased())")!
    }

    /// Shares the link only. The preview card carries the post's first line,
    /// so sending the text as well would show it twice.
    static func sharePost(_ post: Post) {
        present(items: [postURL(id: post.id)])
    }

    /// Share raw text only (used by the discarded-post "copy text" action).
    static func shareText(_ text: String) {
        present(items: [text])
    }

    private static func present(items: [Any]) {
        let activityController = UIActivityViewController(activityItems: items, applicationActivities: nil)

        guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let rootVC = windowScene.windows.first?.rootViewController
        else { return }

        var topVC = rootVC
        while let presented = topVC.presentedViewController {
            topVC = presented
        }

        activityController.popoverPresentationController?.sourceView = topVC.view
        topVC.present(activityController, animated: true)
    }
}
