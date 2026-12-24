package com.airbridge.pairing

import androidx.annotation.StringRes
import com.airbridge.R

/** Where the pairing started by the last scanned QR code stands; the pairing screen shows it. */
sealed interface PairingState {
    data object Idle : PairingState
    data object InProgress : PairingState

    /** The Mac accepted this phone and proved it holds the key from the QR code. */
    data class Paired(val deviceName: String) : PairingState
    data class Failed(val reason: PairingFailure) : PairingState
}

enum class PairingFailure(@param:StringRes val message: Int) {
    MAC_OUTDATED(R.string.pairing_failed_mac_outdated),
    NO_KEY(R.string.pairing_failed_no_key),
    UNREACHABLE(R.string.pairing_failed_unreachable),
    REJECTED(R.string.pairing_failed_rejected),
    NOT_VERIFIED(R.string.pairing_failed_not_verified),
}
