package com.airbridge.island

import android.content.Context
import android.content.Intent
import android.os.SystemClock

/**
 * Most do Atola (wyspa w stylu Dynamic Island na tym samym telefonie): postęp przesyłania plików
 * pokazuje się na wyspie. Komunikat idzie tylko do pakietu Atola i tylko z uprawnieniem
 * podpisu, więc gdy Atola nie ma, nic się nie dzieje, a obca aplikacja go nie odbierze.
 */
object AtolIsland {
    const val ATOL_PACKAGE = "pl.baszewski.wyspa"
    const val ACTION = "pl.baszewski.atol.action.LIVE_ACTIVITY"
    const val PERMISSION = "pl.baszewski.atol.permission.LIVE_ACTIVITY"

    const val STATE_RUNNING = "running"
    const val STATE_DONE = "done"
    const val STATE_ENDED = "ended"

    /** Postęp wysyłamy najwyżej co tyle ms (Atol i tak animuje płynnie między wartościami). */
    private const val MIN_INTERVAL_MS = 150L

    private var lastSentAt = 0L

    /**
     * Czy na telefonie jest Atol: wtedy postęp pokazuje wyspa, a powiadomienie nie prosi o Live
     * Update (bez drugiego chipa w pasku statusu); zwykłe powiadomienie w panelu zostaje.
     */
    fun isPresent(context: Context): Boolean =
        runCatching { context.packageManager.getPackageInfo(ATOL_PACKAGE, 0) }.isSuccess

    fun send(
        context: Context,
        id: String,
        title: String,
        subtitle: String?,
        kind: String,
        progress: Float,
        state: String,
    ) {
        val now = SystemClock.elapsedRealtime()
        if (state == STATE_RUNNING && now - lastSentAt < MIN_INTERVAL_MS) return
        lastSentAt = now
        val intent = Intent(ACTION)
            .setPackage(ATOL_PACKAGE)
            .putExtra("id", id)
            .putExtra("title", title)
            .putExtra("subtitle", subtitle)
            .putExtra("kind", kind)
            .putExtra("progress", progress)
            .putExtra("state", state)
            .putExtra("source", context.packageName)
        runCatching { context.sendBroadcast(intent) }
    }
}
