import SwiftUI
import Pairing

struct OnboardingView: View {
    let pairingService: PairingService
    let connectionService: ConnectionService
    /// Makes the Mac visible to phones; macOS then asks for Local Network access.
    let startNetwork: () -> Void
    let onComplete: () -> Void

    static let pageKey = "onboardingPage"
    private enum Page: Int, CaseIterable { case welcome, howItWorks, permissions, connect }
    /// Saved, so a restart in the middle returns to the same page: macOS
    /// quits the app when a permission changes.
    @AppStorage(Self.pageKey) private var page = Page.welcome
    @State private var showPairing = false
    @State private var host = HostWindow()


    // Laid out like Apple's own welcome windows: a symbol, a large title, one
    // line of text and a short list, with standard push buttons underneath.
    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                // Every page laid out invisibly: the stack takes the height of
                // the tallest one, so the fixed-size window fits all of them in
                // either language and the buttons never move.
                ForEach(Page.allCases, id: \.self) { content(for: $0) }
                    .hidden()
                    .accessibilityHidden(true)

                content(for: page)
                    .id(page)
                    .transition(.opacity)
            }

            bottomBar
        }
        .frame(width: 620)
        .fixedSize(horizontal: false, vertical: true)
        // The page carries its own title; the title bar keeps only the
        // window buttons.
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .airbridgeDebugAction)) { note in
            if let action = note.object as? String, action.hasPrefix("onboarding-"),
               let target = Int(action.dropFirst(11)).flatMap(Page.init(rawValue:)) { page = target }
        }
        #endif
        .task(id: page) {
            // Live while the page is open; the hidden copies must not watch.
            if page == .permissions { await PermissionCenter.shared.watch(in: host) }
        }
        .background(WindowAccessor { [host] window in host.window = window })
        .sheet(isPresented: $showPairing) {
            PairingView(
                pairingService: pairingService,
                connectionService: connectionService,
                isPresented: $showPairing
            )
            .onChange(of: connectionService.isConnected) { _, connected in
                if connected {
                    showPairing = false
                    onComplete()
                }
            }
        }
    }

    @ViewBuilder
    private func content(for page: Page) -> some View {
        switch page {
        case .welcome: welcomePage
        case .howItWorks: howItWorksPage
        case .permissions: permissionsPage
        case .connect: connectPage
        }
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        HStack {
            if page != .welcome {
                Button("Back") { move(by: -1) }
            }
            Spacer()
            if page == .connect {
                Button("Set Up Later", action: onComplete)
                Button("Pair Device…") {
                    // The page has explained it by now, so macOS may ask.
                    startNetwork()
                    showPairing = true
                }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Continue") { move(by: 1) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }

    private func move(by step: Int) {
        guard let target = Page(rawValue: page.rawValue + step) else { return }
        withAnimation(.airbridgeQuick) { page = target }
    }

    // MARK: - Pages

    private var welcomePage: some View {
        pageLayout(
            title: "AirBridge",
            subtitle: String(localized: "Your phone and Mac, finally on the same team.")
        ) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .scaledToFit()
                .accessibilityHidden(true)
        } content: {
            featureList {
                featureRow(
                    "doc.on.clipboard",
                    String(localized: "Shared Clipboard"),
                    String(localized: "Copy on one device and paste on the other."))
                featureRow(
                    "photo.on.rectangle",
                    String(localized: "Files and Photos"),
                    String(localized: "Browse and transfer them directly, without the cloud."))
                featureRow(
                    "rectangle.on.rectangle",
                    String(localized: "Screen Sharing"),
                    String(localized: "See your phone screen on your Mac, and your Mac screen on your phone."))
                featureRow(
                    "bell.badge",
                    String(localized: "Notifications and Messages"),
                    String(localized: "Get your phone's notifications and texts on your Mac."))
            }
        }
    }

    private var howItWorksPage: some View {
        pageLayout(
            title: String(localized: "How It Works"),
            subtitle: String(localized: "Your devices connect directly over your local network.")
        ) {
            headerSymbol("macbook.and.iphone")
        } content: {
            featureList {
                featureRow(
                    "wifi",
                    String(localized: "Same Wi-Fi Network"),
                    String(localized: "Your phone and Mac must be connected to the same network."))
                featureRow(
                    "magnifyingglass",
                    String(localized: "Automatic Discovery"),
                    String(localized: "Your phone finds your Mac on its own, without entering IP addresses."))
                featureRow(
                    "lock",
                    String(localized: "Privacy"),
                    String(localized: "Your data never goes to the cloud and stays on your network."))
                featureRow(
                    "network.slash",
                    String(localized: "Works Offline"),
                    String(localized: "A local network is enough. No internet connection is needed."))
            }
        }
    }

    private var permissionsPage: some View {
        pageLayout(
            title: String(localized: "Permissions"),
            subtitle: String(localized: "These permissions are optional. You can grant them later in Settings.")
        ) {
            headerSymbol("checkmark.shield")
        } content: {
            Form {
                PermissionRows()
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 40)
        }
    }

    private var connectPage: some View {
        pageLayout(
            title: String(localized: "Pair with Your Phone"),
            subtitle: String(localized: "You only need to pair once.")
        ) {
            headerSymbol("qrcode")
        } content: {
            featureList {
                featureRow(
                    "iphone",
                    String(localized: "Open AirBridge on Your Phone"),
                    String(localized: "Your phone must be on the same Wi-Fi network as your Mac."))
                featureRow(
                    "qrcode.viewfinder",
                    String(localized: "Scan the QR Code"),
                    String(localized: "Click “Pair Device…” to show the code on your Mac."))
                featureRow(
                    "network",
                    String(localized: "Allow Local Network Access"),
                    String(localized: "macOS asks for this during pairing. Without it, your phone cannot find your Mac automatically."))
            }
        }
    }

    // MARK: - Components

    /// The shared page frame: the symbol, title and text sit in the same place
    /// on every page.
    private func pageLayout<Header: View, Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            header()
                .frame(height: 80)
            Text(title)
                .font(.largeTitle.bold())
                .padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            content()
                .padding(.top, 28)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
    }

    private func headerSymbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 56))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
    }

    private func featureList<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 20) { rows() }
            .frame(width: 420, alignment: .leading)
    }

    private func featureRow(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.title)
                .foregroundStyle(.tint)
                .frame(width: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
