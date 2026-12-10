import SwiftUI
import UIKit

struct RetryAsyncImage<Content: View, Placeholder: View>: View {
    let url: URL?
    let maxRetries: Int
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var attempt = 0
    @State private var failed = false

    init(
        url: URL?,
        maxRetries: Int = 3,
        @ViewBuilder content: @escaping (Image) -> Content,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.maxRetries = maxRetries
        self.content = content
        self.placeholder = placeholder
    }

    var body: some View {
        AsyncImage(url: url, transaction: .init(animation: .easeIn(duration: 0.15))) { phase in
            switch phase {
            case .success(let image):
                content(image)
            case .failure:
                if attempt < maxRetries {
                    placeholder()
                        .onAppear { scheduleRetry() }
                } else {
                    placeholder()
                }
            default:
                placeholder()
            }
        }
        .id(attempt)
    }

    private func scheduleRetry() {
        let delay = Double(attempt + 1) * 1.5
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            attempt += 1
        }
    }
}

// MARK: - Full-screen photo viewer

/// Which photo is open in the viewer. Identifiable so it can drive a cover.
struct ViewedPhoto: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Full-screen viewer for a posted photo: pinch or double tap to zoom, drag to
/// pan, pull down (while not zoomed) or tap Done to close.
struct PhotoViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()

            if let image {
                ZoomableImage(image: image, onPullDown: { dismiss() })
                    .ignoresSafeArea()
            } else if failed {
                Text("Couldn't load the photo.")
                    .font(BTFont.body(size: 14))
                    .foregroundStyle(Color.btText2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .tint(Color.btText2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Button { dismiss() } label: {
                Text("Done")
                    .font(BTFont.bodySemibold(size: 14))
                    .foregroundStyle(Color.btText)
                    .padding(.horizontal, BTSpacing.lg)
                    .padding(.vertical, BTSpacing.sm)
                    .background(Color.black.opacity(0.55))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.leading, BTSpacing.lg)
            .padding(.top, BTSpacing.sm)
        }
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    /// The feed already downloaded this photo, so this normally comes straight
    /// from the shared URL cache.
    private func load() async {
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if let loaded = UIImage(data: data) {
                image = loaded
            } else {
                failed = true
            }
        } catch {
            failed = true
        }
    }
}

/// A scroll view that zooms one image. UIKit does the pinch and pan; SwiftUI's
/// own gestures can't pan a zoomed image without fighting each other.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let onPullDown: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPullDown: onPullDown) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceVertical = true   // lets a pull-down register at 1x
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.backgroundColor = .black

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            imageView.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            imageView.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        context.coordinator.imageView = imageView

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {}

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?
        let onPullDown: () -> Void

        init(onPullDown: @escaping () -> Void) { self.onPullDown = onPullDown }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        /// Double tap: zoom in on the tapped point, or back out if already zoomed.
        @objc func doubleTapped(_ gesture: UITapGestureRecognizer) {
            guard let scroll = gesture.view as? UIScrollView else { return }
            if scroll.zoomScale > 1 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
                scroll.zoom(
                    to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                               width: size.width, height: size.height),
                    animated: true)
            }
        }

        /// Pull down past a threshold while not zoomed: close.
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if scrollView.zoomScale <= 1.01 && scrollView.contentOffset.y < -80 {
                onPullDown()
            }
        }
    }
}
