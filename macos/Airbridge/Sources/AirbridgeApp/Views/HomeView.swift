import BatteryWidgetUI
import SwiftUI
import Protocol
import UniformTypeIdentifiers

/// Home: what is new on the connected phone and what can be done with it: the
/// actions that need it, its newest photos, the files that last went either
/// way, and its batteries. What is rarely looked up (model, storage, address,
/// disconnecting) waits behind the info button, as for a device in System Settings. With several phones connected the
/// page is the active one, the phone the toolbar switcher names, and the rest
/// are rows underneath. Only system components in a grouped `Form`: no custom
/// cards, bars or indicators.
struct HomeView: View {
    let connectionService: ConnectionService
    let fileTransferService: FileTransferService
    let pairingService: PairingService
    let bluetoothAudio: BluetoothAudioService
    let galleryService: GalleryService
    /// Shows the gallery, with this photo open unless it is nil.
    let openGallery: (String?) -> Void

    @State private var viewModel: HomeViewModel
    @State private var sender: TransferViewModel
    @State private var isDropTargeted = false
    @State private var showPairing = false
    @State private var showInfo = false
    /// This tab is the one shown; a hidden one must not keep asking the phone.
    @State private var isShown = false
    /// How many photos fit in the row.
    @State private var photoCount = 6
    /// The window hosting this page, held weakly, so the refresh loop can ask
    /// whether that window (not the whole app) is on screen.
    @State private var host = HostWindow()

    init(
        connectionService: ConnectionService,
        fileTransferService: FileTransferService,
        pairingService: PairingService,
        bluetoothAudio: BluetoothAudioService,
        galleryService: GalleryService,
        openGallery: @escaping (String?) -> Void
    ) {
        self.connectionService = connectionService
        self.fileTransferService = fileTransferService
        self.pairingService = pairingService
        self.bluetoothAudio = bluetoothAudio
        self.galleryService = galleryService
        self.openGallery = openGallery
        self._viewModel = State(initialValue: HomeViewModel(
            connectionService: connectionService,
            fileTransferService: fileTransferService
        ))
        self._sender = State(initialValue: TransferViewModel(fileTransferService: fileTransferService))
    }

    var body: some View {
        let vm = viewModel
        Group {
            if vm.isConnected, !vm.connectedDevices.isEmpty {
                devicesForm(vm)
            } else {
                unavailableView(vm)
            }
        }
        .sheet(isPresented: $showPairing) {
            PairingView(
                pairingService: pairingService,
                connectionService: connectionService,
                isPresented: $showPairing
            )
        }
        .background(WindowAccessor { [host] window in host.window = window })
        .task {
            // Odświeżaj DeviceInfo co 10 s, by stan/czas ładowania był na żywo,
            // ale tylko gdy okno z tą stroną jest na ekranie. Widoczność całej
            // apki nie wystarcza: wyspa pod notchem jest widoczna zawsze, więc
            // przy zamkniętym oknie każde zapytanie budziło telefon na darmo.
            // Zdjęcia co 30 s: telefon sam nie zgłasza nowych.
            var round = 0
            while !Task.isCancelled {
                if connectionService.isConnected, isShown, host.isOnScreen {
                    connectionService.requestDeviceInfo()
                    fileTransferService.recentFiles.refresh()
                    if round % 3 == 0 { galleryService.refreshNewest() }
                    round += 1
                }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
        .onAppear {
            isShown = true
            fileTransferService.recentFiles.refresh()
            galleryService.refreshNewest()
        }
        .onDisappear {
            isShown = false
            showInfo = false
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .airbridgeDebugAction)) { note in
            switch note.object as? String {
            case "home-drop": isDropTargeted.toggle()
            case "home-info": showInfo = true
            case "home-info-off": showInfo = false
            case "home-all": openGallery(nil)
            case "home-photo": openGallery(galleryService.photos.dropFirst(1).first?.id)
            case "home-ring": connectionService.isRinging ? connectionService.stopRingPhone() : connectionService.ringPhone()
            case let action? where action.hasPrefix("home-photo-"):
                if let n = Int(action.dropFirst("home-photo-".count)) { openGallery(galleryService.photos.dropFirst(n).first?.id) }
            default: break
            }
        }
        #endif
        // Another phone, or the first one: its photos right away.
        .onChange(of: connectionService.activeDeviceId) { _, id in
            showInfo = false
            if id != nil, isShown { galleryService.refreshNewest() }
        }
    }

    // MARK: - Connected

    private func devicesForm(_ vm: HomeViewModel) -> some View {
        // The page follows the active phone, so choosing another one, here or
        // in the toolbar, visibly swaps the whole page instead of moving a
        // checkmark between two identical stacks.
        let active = connectionService.activeDevice
        let others = vm.connectedDevices.filter { $0.connectionId != active?.connectionId }
        return Form {
            if let active {
                Section {
                    deviceHeader(active)
                } footer: {
                    actions
                        // A footer starts where the text of a section does;
                        // these are as wide as the section itself.
                        .padding(.horizontal, -10)
                }
            }

            if vm.isTransferring {
                Section(L10n.fileTransfer) {
                    transferRow(vm)
                }
            }

            if showsPhotos {
                Section {
                    photoRow
                } header: {
                    sectionHeader("Recent Photos", link: "Show All") { openGallery(nil) }
                }
            }

            if !recentFiles.isEmpty {
                Section {
                    ForEach(recentFiles) { RecentFileRow(file: $0) }
                } header: {
                    sectionHeader("Recent Files", link: "Show in Finder", action: showReceivedFiles)
                }
            }

            if let info = active?.deviceInfo {
                Section("Batteries") {
                    batteries(info)
                }
            }

            if bluetoothAudio.enabled, headphonesVisible {
                Section {
                    headphonesRow
                } footer: {
                    if connectionService.headphoneHandoffPhase == .failed {
                        Text("Headphone handoff failed. Make sure the headphones are on and paired with both devices.")
                            .foregroundStyle(.red)
                    }
                }
            }

            if !others.isEmpty {
                Section {
                    ForEach(others) { device in
                        LabeledContent {
                            Button("Use This Phone") {
                                connectionService.setActiveDevice(device.connectionId)
                            }
                        } label: {
                            Text(displayName(device))
                            Text(statusText(device))
                        }
                    }
                } header: {
                    Text("Other Devices")
                } footer: {
                    Text("Gallery, Files, Messages and sending files use the selected phone.")
                }
            }
        }
        .formStyle(.grouped)
        .animation(.default, value: active?.connectionId)
        .animation(.default, value: vm.isTransferring)
        .animation(.default, value: recentFiles)
        // The whole page takes files for the phone. The accent outline is the
        // Finder's, around a folder window about to take a drop.
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.tint, lineWidth: 3)
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            sender.sendDropped(providers)
            return true
        }
    }

    private var recentFiles: [RecentFiles.Entry] { fileTransferService.recentFiles.shown }

    /// The folder received files land in; before the first of them, the newest
    /// of the files sent.
    private func showReceivedFiles() {
        let folder = FileTransferService.downloadFolder()
        if FileManager.default.fileExists(atPath: folder.path) {
            NSWorkspace.shared.open(folder)
        } else if let newest = recentFiles.first {
            NSWorkspace.shared.activateFileViewerSelecting([newest.url])
        }
    }

    /// A section title with a link to everything the section shows a part of.
    private func sectionHeader(_ title: LocalizedStringKey, link: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button(link, action: action)
                .buttonStyle(.link)
                .font(.callout)
        }
    }

    /// The phone itself, laid out like the account row at the top of System
    /// Settings: the wallpaper as a round picture on the left, the name and
    /// the model beside it.
    private func deviceHeader(_ device: ConnectedDevice) -> some View {
        HStack(spacing: 14) {
            DeviceAvatar(wallpaper: device.wallpaper, size: 64)

            VStack(alignment: .leading, spacing: 2) {
                Text(displayName(device))
                    .font(.title2.weight(.semibold))
                if let info = device.deviceInfo {
                    Text(String(localized: "Android \(info.androidVersion), connected"))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button { showInfo = true } label: {
                Label("Phone Info", systemImage: "info.circle")
                    .labelStyle(.iconOnly)
                    .font(.title3)
            }
            .buttonStyle(.borderless)
            .help("Show phone info")
            .popover(isPresented: $showInfo, arrowEdge: .bottom) { phoneInfo(device) }
        }
        .padding(.vertical, 4)
        // A different phone is a different header: it cross-fades as a whole
        // instead of morphing one wallpaper and name into the other.
        .id(device.connectionId)
        .transition(.opacity)
    }

    /// What the info button shows.
    private func phoneInfo(_ device: ConnectedDevice) -> some View {
        Form {
            Section {
                if let info = device.deviceInfo {
                    LabeledContent("Model", value: "\(Self.brand(info.manufacturer)) \(info.model)")
                    LabeledContent("Android", value: info.androidVersion)
                    if info.totalStorageBytes > 0 { storageRow(info) }
                }
                if let ip = device.clientIP {
                    LabeledContent("IP Address", value: ip)
                }
                LabeledContent("Connection") {
                    Button(L10n.disconnect) {
                        showInfo = false
                        viewModel.disconnect()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Actions

    private var actions: some View {
        let ringing = connectionService.isRinging
        let canCapture = connectionService.phoneCanCapture
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ActionButton(title: String(localized: "Send File…"), symbol: "paperplane") {
                    sender.chooseFiles()
                }
                .help("Choose files, or drag them onto this page")
                ActionButton(title: ringing ? (String(localized: "Stop Ringing (short)", defaultValue: "Stop Ringing"))
                                            : String(localized: "Ring Phone (short)", defaultValue: "Ring Phone"),
                             symbol: ringing ? "bell.slash" : "bell.and.waves.left.and.right") {
                    if ringing { connectionService.stopRingPhone() } else { connectionService.ringPhone() }
                }
                ActionButton(title: L10n.capturePhotoShort, symbol: "camera") {
                    fileTransferService.requestCapture(.photo)
                }
                .disabled(!canCapture)
                ActionButton(title: L10n.captureScanShort, symbol: "doc.viewfinder") {
                    fileTransferService.requestCapture(.scan)
                }
                .disabled(!canCapture)
            }
            if !canCapture {
                Text(L10n.captureNeedsPermission)
                    .padding(.horizontal, 10)
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Photos

    /// Hidden once the phone has said it has none, or gave no answer.
    private var showsPhotos: Bool {
        !galleryService.photos.isEmpty || !(galleryService.isCurrent || galleryService.loadFailed)
    }

    /// One row of the newest photos, as many as the window has room for.
    private var photoRow: some View {
        let photos = Array(galleryService.photos.prefix(photoCount))
        return HStack(spacing: 6) {
            ForEach(photos) { photo in
                PhotoTile(photo: photo, galleryService: galleryService) { openGallery(photo.id) }
            }
            // Keeps the size of the tiles while the photos load, or with only a few of them.
            ForEach(photos.count..<max(photoCount, photos.count), id: \.self) { _ in
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .background(.quaternary.opacity(photos.isEmpty ? 1 : 0), in: .rect(cornerRadius: 8))
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
        .onGeometryChange(for: Int.self) { min(max(Int(($0.size.width + 6) / 100), 4), 12) } action: { photoCount = $0 }
    }

    // MARK: - Batteries and storage

    /// The phone and what is connected to it, with the rings of the widget.
    private func batteries(_ info: DeviceInfo) -> some View {
        let phone = BatteryDevice(id: "phone", name: info.name, kind: .phone,
                                  percent: info.batteryPercent, isCharging: info.batteryCharging)
        let devices = [phone] + PhoneAccessories.shared.visible(of: info)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading),
                                        count: min(devices.count, 3)),
                         alignment: .leading, spacing: 14) {
            ForEach(devices) { device in
                HStack(spacing: 10) {
                    BatteryRing(device: device, size: 44)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(device.percent, format: .percent)
                            .font(.title3.weight(.medium))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text(device.name)
                            .foregroundStyle(.secondary)
                        if device.isCharging {
                            Text(chargingText(info))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(device.name)
                .accessibilityValue(spokenBattery(device, info))
            }
        }
        .padding(.vertical, 2)
    }

    /// Storage as a capacity bar, the way System Settings shows it: the value
    /// in the row, the bar under it.
    private func storageRow(_ info: DeviceInfo) -> some View {
        let used = Double(info.totalStorageBytes - info.freeStorageBytes) / Double(info.totalStorageBytes)
        return VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Storage") {
                Text(String(localized: "\(Self.bytes(info.freeStorageBytes)) available of \(Self.bytes(info.totalStorageBytes))"))
                    .contentTransition(.numericText())
            }
            ProgressView(value: min(max(used, 0), 1))
                .progressViewStyle(.linear)
        }
    }

    private func transferRow(_ vm: HomeViewModel) -> some View {
        ProgressView(value: vm.transferProgress) {
            Text(vm.transferFileName)
                .lineLimit(1)
                .truncationMode(.middle)
        } currentValueLabel: {
            Text([formatSpeed(vm.transferSpeed), formatEta(vm.transferEta)]
                    .filter { !$0.isEmpty }
                    .joined(separator: ", "))
                .contentTransition(.numericText())
        }
    }

    private var headphonesVisible: Bool {
        connectionService.phoneHeadphoneState?.connected == true
            || bluetoothAudio.selectedConnected
            || connectionService.headphoneHandoffPhase != .idle
    }

    private var headphonesRow: some View {
        HeadphonesRow(name: headphoneName,
                      onPhone: connectionService.phoneHeadphoneState?.connected == true,
                      phase: connectionService.headphoneHandoffPhase,
                      moveToMac: { connectionService.takeoverHeadphones() },
                      moveToPhone: { connectionService.sendHeadphonesToPhone() })
    }

    private var headphoneName: String {
        if let n = connectionService.phoneHeadphoneState?.name, !n.isEmpty { return n }
        if let n = bluetoothAudio.selectedName, !n.isEmpty { return n }
        return String(localized: "Headphones")
    }

    // MARK: - Not connected

    @ViewBuilder
    private func unavailableView(_ vm: HomeViewModel) -> some View {
        if !vm.hasPairedDevices {
            ContentUnavailableView {
                Label("No Paired Devices", systemImage: "smartphone")
            } description: {
                Text("Pair your phone to get started.")
            } actions: {
                Button(L10n.pairDevice) { showPairing = true }
                    .buttonStyle(.borderedProminent)
            }
        } else if vm.phase == .disconnected || vm.phase == .error {
            ContentUnavailableView {
                Label(vm.phase == .error ? vm.statusMessage : String(localized: "Disconnected"),
                      systemImage: "smartphone.slash")
            } description: {
                Text("Reconnect to resume.")
            } actions: {
                Button(L10n.reconnect) { vm.reconnect() }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView {
                Label("Looking for Your Phone", systemImage: "smartphone")
            } description: {
                VStack(spacing: 12) {
                    Text("Open AirBridge on the phone on the same Wi-Fi network.")
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    // MARK: - Formatting

    private func displayName(_ device: ConnectedDevice) -> String {
        if let name = device.deviceInfo?.name, !name.isEmpty { return name }
        return device.name
    }

    /// "Połączono, 61%": the one line under a phone that is not the active one.
    private func statusText(_ device: ConnectedDevice) -> String {
        let connected = String(localized: "Connected")
        guard let info = device.deviceInfo else { return connected }
        return "\(connected), \(info.batteryPercent.formatted(.percent))"
    }

    /// "Ładowanie" or "Do pełna za 33 min".
    private func chargingText(_ info: DeviceInfo) -> String {
        if info.chargeTimeRemainingMs > 0 {
            let left = formatChargeTime(info.chargeTimeRemainingMs)
            return String(localized: "Full in \(left)")
        }
        return String(localized: "Charging")
    }

    private func spokenBattery(_ device: BatteryDevice, _ info: DeviceInfo) -> String {
        guard device.isCharging else { return device.percent.formatted(.percent) }
        guard info.chargeTimeRemainingMs > 0 else { return String(localized: "\(device.percent)%, charging") }
        let left = formatChargeTime(info.chargeTimeRemainingMs)
        return String(localized: "\(device.percent)%, full in \(left)")
    }

    /// "samsung" → "Samsung": manufacturers report their name in any case.
    private static func brand(_ manufacturer: String) -> String {
        manufacturer.prefix(1).uppercased() + manufacturer.dropFirst()
    }

    private static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    private func formatSpeed(_ speed: Double) -> String {
        speed > 1024 ? String(localized: "\(Self.bytes(Int64(speed)))/s", comment: "Transfer speed, such as 12 MB/s") : ""
    }

    private func formatEta(_ eta: Int) -> String {
        guard eta > 3 else { return "" }
        let f = DateComponentsFormatter()
        f.unitsStyle = .short
        f.allowedUnits = [.minute, .second]
        return f.string(from: Double(eta)) ?? ""
    }
}

/// A symbol over its title, one of a row of equally wide buttons.
private struct ActionButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.title3)
                    .frame(height: 20)
                Text(title)
                    .font(.callout)
                    .lineLimit(1)
                    // Longer languages at the narrowest window.
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle)
    }
}

/// A file that went to or came from the phone; a click opens it.
struct RecentFileRow: View {
    let file: RecentFiles.Entry

    var body: some View {
        Button { FileTransferService.open(file.url) } label: {
            HStack(spacing: 10) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(file.fromPhone ? "From phone, \(size)" : "To phone, \(size)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                TimelineView(.everyMinute) { context in
                    Text(Self.age(of: file.date, at: max(context.date, file.date)))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open") { FileTransferService.open(file.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
        }
        .help(file.name)
    }

    private var size: String { ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file) }

    /// By its type rather than read from the file, which may lie in a folder
    /// macOS asks about.
    private var icon: NSImage {
        let type = file.isFolder ? UTType.folder : UTType(filenameExtension: file.url.pathExtension) ?? .data
        return NSWorkspace.shared.icon(for: type)
    }

    /// "now", "5 minutes ago", "yesterday".
    static func age(of date: Date, at now: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        // Seconds would be out of date as soon as they are read.
        return formatter.localizedString(for: now.timeIntervalSince(date) < 60 ? now : date, relativeTo: now)
    }
}

/// A square photo that opens in the gallery.
private struct PhotoTile: View {
    let photo: GalleryPhotoMeta
    let galleryService: GalleryService
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image = galleryService.thumbnail(for: photo.id).image {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .clipShape(.rect(cornerRadius: 8))
                .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onAppear { galleryService.requestThumbnail(photoId: photo.id) }
        // The pointer is there a moment before the click: the large image is
        // then usually here when the photo opens.
        .onHover { if $0 { galleryService.requestPreview(photoId: photo.id) } }
        .accessibilityLabel(photo.spokenName)
        .help(photo.takenDate?.formatted(date: .long, time: .shortened) ?? photo.filename)
    }
}
