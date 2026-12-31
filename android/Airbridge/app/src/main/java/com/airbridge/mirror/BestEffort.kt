package com.airbridge.mirror

import android.util.Log

/**
 * A step that may fail without consequence, such as releasing a codec the
 * system has already torn down: the failure is logged and the next step runs.
 */
internal inline fun bestEffort(tag: String, what: String, step: () -> Unit) {
    try {
        step()
    } catch (e: Exception) {
        Log.d(tag, "$what failed, ignored", e)
    }
}
