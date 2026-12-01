import SwiftUI
import Pairing

struct PairingView: View {
    let pairingService: PairingService
    let connectionService: ConnectionService
    @Binding var isPresented: Bool

    @State private var viewModel: PairingViewModel?

    private var isPL: Bool { L10n.isPL }

    var body: some View {
        // A plain macOS sheet: content centered on the sheet's own background,
        // the action button bottom-trailing. No card inside the sheet.
        VStack(spacing: 0) {
            if let vm = viewModel {
                Group {
                    if vm.phase == 2 {
                        pairedContent(vm)
                    } else {
                        qrContent(vm)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack {
                    Spacer()
                    if vm.phase == 2 {
                        Button(isPL ? "Gotowe" : "Done") {
                            pairingService.refreshPairedDevices()
                            isPresented = false
                        }
                        .keyboardShortcut(.defaultAction)
                    } else {
                        Button(L10n.close) { isPresented = false }
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 400, height: 500)
        // The QR code and the "Paired!" confirmation swap with a spring, not a cut.
        .animation(.spring(duration: 0.45, bounce: 0.15), value: viewModel?.phase)
        .animation(.easeOut(duration: 0.3), value: viewModel?.qrImage != nil)
        .onAppear {
            if viewModel == nil {
                let vm = PairingViewModel(
                    pairingService: pairingService,
                    connectionService: connectionService
                )
                vm.generateQR()
                viewModel = vm
            }
        }
        .onChange(of: connectionService.pairedSignal) { _, _ in
            viewModel?.onPaired()
        }
    }

    private func qrContent(_ vm: PairingViewModel) -> some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text(L10n.pairTitle).font(.ab(.title2, weight: .semibold))
                Text(L10n.pairDesc).font(.ab(.subheadline)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if let qrImage = vm.qrImage {
                    Image(nsImage: qrImage).interpolation(.none).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .transition(.opacity)
                } else if let errorMessage = vm.errorMessage {
                    Text(errorMessage).font(.ab(.callout)).foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                } else {
                    ProgressView()
                }
            }
            .frame(width: 256, height: 256)
            if vm.errorMessage == nil {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(isPL ? "Czekam na połączenie…" : "Waiting for connection…")
                }
                .font(.ab(.callout))
                .foregroundStyle(.secondary)
            }
        }
        .transition(.opacity)
    }

    private func pairedContent(_ vm: PairingViewModel) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(.green)
                .symbolEffect(.bounce, options: .nonRepeating, value: vm.phase)
            Text(isPL ? "Sparowano" : "Paired").font(.ab(.title2, weight: .semibold))
            Text(vm.pairedDeviceName).font(.ab(.title3)).foregroundStyle(.secondary)
            Text(isPL ? "Urządzenia są teraz połączone." : "Your devices are now connected.")
                .font(.ab(.subheadline)).foregroundStyle(.secondary)
        }
        .transition(.scale(scale: 0.9).combined(with: .opacity))
    }
}
