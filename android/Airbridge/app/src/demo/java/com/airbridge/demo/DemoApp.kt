package com.airbridge.demo

import android.app.Activity
import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.core.content.edit
import com.airbridge.AirbridgeApp
import com.airbridge.BuildConfig
import com.airbridge.R
import com.airbridge.clipboard.ClipboardHistory
import com.airbridge.clipboard.ClipboardSource
import com.airbridge.mirror.ReverseMirrorActivity
import com.airbridge.protocol.MacInfo
import com.airbridge.protocol.Message
import com.airbridge.security.PairedDevice
import com.airbridge.security.PairedDeviceStore
import com.airbridge.service.ActivityItem
import com.airbridge.service.AirbridgeService
import com.airbridge.ui.MainActivity
import com.airbridge.ui.PREF_COLOR_STYLE
import com.airbridge.ui.PREF_ONBOARDING_DONE
import com.airbridge.ui.PREF_THEME_MODE
import com.airbridge.ui.currentMirrorIntent
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/**
 * The demo build's application: a connected "MacBook Pro" with invented files,
 * activity and clipboard, all in memory, for README screenshots. Nothing here
 * opens a socket, runs discovery or starts the service.
 *
 * Scenes, chosen when MainActivity starts:
 *   adb shell am start -n com.airbridge.demo/com.airbridge.ui.MainActivity --es demo_scene transfer
 * "transfer" shows a file on its way to the Mac (Home card and Live Update),
 * "mac-screen" the Mac's screen with a picture in place of the video (pushed
 * into the app's files folder with run-as, as mac-screen.png), anything else (or
 * nothing) the idle Home. --es demo_theme light|dark and --es demo_style
 * system|tonal|vibrant|fidelity set the appearance first. --ei demo_photo_ms
 * sets how long a photo takes to arrive when opened in the Files tab.
 */
class DemoApp : AirbridgeApp() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    override fun onCreate() {
        super.onCreate()
        seedPreferences()
        seedConnection()
        seedActivity()
        serveFileListings()
        servePhotos()
        registerActivityLifecycleCallbacks(SceneSwitcher())
    }

    private fun seedPreferences() {
        getSharedPreferences("airbridge_prefs", Context.MODE_PRIVATE).edit {
            putBoolean(PREF_ONBOARDING_DONE, true)
        }
        val store = PairedDeviceStore(this)
        if (store.getAll().none { it.deviceName == MAC_NAME }) {
            store.add(
                PairedDevice(
                    deviceName = MAC_NAME,
                    publicKeyBase64 = "ZGVtby1tYWMtcHVibGljLWtleQ==",
                    publicKeyFingerprint = "demo",
                    pairedAt = System.currentTimeMillis() - 41L * DAY,
                    certFingerprint = "demo",
                )
            )
        }
    }

    private fun seedConnection() {
        AirbridgeService.connectedDeviceName.value = MAC_NAME
        AirbridgeService.connectedHost.value = "10.0.0.24"
        AirbridgeService.mirrorPortFlow.value = 8767
        AirbridgeService.connectedSince.value = System.currentTimeMillis() - 2 * HOUR
        AirbridgeService.macWallpaper.value = DemoImages.wallpaperBase64()
        AirbridgeService.macInfo.value = MacInfo(
            name = MAC_NAME,
            model = "MacBook Pro 14-inch",
            chip = "Apple M5 Pro",
            osVersion = "macOS 27.3",
            cpuCores = 12,
            cpuLoadPercent = 18,
            totalRamBytes = 24L * GB,
            usedRamBytes = 13_900L * MB,
            totalStorageBytes = 1_000L * GB,
            freeStorageBytes = 412L * GB,
            batteryPercent = 82,
            batteryCharging = false,
            onACPower = false,
            uptimeSeconds = 3L * 24 * 3600 + 5 * 3600,
            appVersion = BuildConfig.VERSION_NAME.substringBefore("-"),
        )
        AirbridgeService.macHeadphoneState.value = Message.HeadphoneState(
            connected = true,
            address = "00:00:00:00:00:00",
            name = "Studio Headphones",
            audioActive = true,
        )
        AirbridgeService.isConnected.value = true
    }

    private fun seedActivity() {
        val now = System.currentTimeMillis()
        val clipSent = now - 12 * MINUTE
        val clipReceived = now - 64 * MINUTE
        ClipboardHistory.add("https://example.com/design-review", ClipboardSource.MAC, clipReceived)
        ClipboardHistory.add("Meeting moved to 3:30 pm, room Aurora", ClipboardSource.PHONE, clipSent)
        AirbridgeService.recentActivity.value = listOf(
            ActivityItem("file_received", "Q4 Roadmap.pdf", now - 3 * MINUTE),
            ActivityItem("clipboard_sent", "", clipSent),
            ActivityItem("file_sent", "Lisbon Sunset.jpg", now - 35 * MINUTE),
            ActivityItem("clipboard_received", "", clipReceived),
            ActivityItem("file_received", "Brand Guidelines.pdf", now - 3 * HOUR),
        )
        AirbridgeService.macFilesThumbnails.value = DemoFiles.thumbnails()
    }

    /** Answers the Files tab's listing requests, as the Mac would. */
    private fun serveFileListings() {
        scope.launch {
            AirbridgeService.macFilesLoading.filter { it }.collect {
                delay(120)
                val path = AirbridgeService.macFilesPath.value
                AirbridgeService.macFilesNeedsPermission.value = false
                AirbridgeService.macFilesEntries.value = DemoFiles.list(path)
                AirbridgeService.macFilesTotal.value = AirbridgeService.macFilesEntries.value.size
                AirbridgeService.macFilesPage.value = 0
                AirbridgeService.macFilesLoadedPath.value = path
                AirbridgeService.macFilesLoading.value = false
            }
        }
    }

    /** Delivers a photo opened in the Files tab after [photoDelayMs], as the Mac would. */
    private fun servePhotos() {
        scope.launch {
            AirbridgeService.macPreview.filterNotNull().filter { it.file == null }.collect { preview ->
                val photo = withContext(Dispatchers.Default) { File(cacheDir, "preview").apply { mkdirs() }.resolve(preview.name).also { DemoImages.writePhoto(preview.name, it) } }
                delay(photoDelayMs)
                AirbridgeService.macPreview.update { if (it?.path == preview.path) it.copy(progress = 1f, file = photo.path) else it }
            }
        }
    }

    private var photoDelayMs = 300L

    private inner class SceneSwitcher : Application.ActivityLifecycleCallbacks {
        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
            // Screenshots are taken over adb on a locked test phone: the demo
            // screens show over the lock screen and keep it awake, without
            // unlocking the device.
            activity.setShowWhenLocked(true)
            activity.setTurnScreenOn(true)
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            if (activity is ReverseMirrorActivity) return DemoMacScreen.showIn(activity)
            if (activity !is MainActivity) return
            applyAppearance(activity.intent)
            activity.intent?.getIntExtra(EXTRA_PHOTO_MS, -1)?.takeIf { it >= 0 }?.let { photoDelayMs = it.toLong() }
            when (activity.intent?.getStringExtra(EXTRA_SCENE)) {
                "transfer" -> showTransfer()
                "mac-screen" -> currentMirrorIntent(activity, 0)?.let(activity::startActivity)
                else -> clearTransfer()
            }
        }

        override fun onActivityStarted(activity: Activity) = Unit
        override fun onActivityResumed(activity: Activity) = Unit
        override fun onActivityPaused(activity: Activity) = Unit
        override fun onActivityStopped(activity: Activity) = Unit
        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
        override fun onActivityDestroyed(activity: Activity) = Unit
    }

    /** Read by the theme as the screen is composed, right after this. */
    private fun applyAppearance(intent: Intent?) {
        getSharedPreferences("airbridge_prefs", Context.MODE_PRIVATE).edit {
            intent?.getStringExtra(EXTRA_THEME)?.let { putString(PREF_THEME_MODE, it) }
            intent?.getStringExtra(EXTRA_STYLE)?.let { putString(PREF_COLOR_STYLE, it) }
        }
    }

    private fun showTransfer() {
        val total = 1_840L * MB
        val progress = 0.62f
        AirbridgeService.transferFileName.value = TRANSFER_FILE
        AirbridgeService.transferIsSending.value = true
        AirbridgeService.transferTotalBytes.value = total
        AirbridgeService.transferSpeedBps.value = 86L * MB
        AirbridgeService.transferEtaSeconds.value = ((total * (1 - progress)) / (86L * MB)).toInt()
        AirbridgeService.transferSpeedHistory.value = listOf(0.4f, 0.7f, 0.85f, 0.8f, 0.9f, 0.88f)
        AirbridgeService.transferProgress.value = progress
        postTransferNotification((progress * 100).toInt())
    }

    private fun clearTransfer() {
        AirbridgeService.transferProgress.value = null
        AirbridgeService.transferFileName.value = null
        (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).cancel(TRANSFER_NOTIFICATION_ID)
    }

    /** The service's transfer Live Update, built the same way with demo values. */
    private fun postTransferNotification(percent: Int) {
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(
            NotificationChannel(
                AirbridgeService.CHANNEL_FILES_ID,
                getString(R.string.channel_files_name),
                NotificationManager.IMPORTANCE_HIGH,
            ).apply { description = getString(R.string.channel_files_desc) }
        )
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = Notification.Builder(this, AirbridgeService.CHANNEL_FILES_ID)
            .setContentTitle(getString(R.string.notification_title_sending, MAC_NAME))
            .setContentText("$TRANSFER_FILE, 86 MB/s")
            .setSmallIcon(R.drawable.ic_notification)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
            if (Build.VERSION.SDK_INT_FULL >= Build.VERSION_CODES_FULL.BAKLAVA_1) {
                builder.setRequestPromotedOngoing(true).setShortCriticalText("$percent%")
            }
            builder.style = Notification.ProgressStyle().apply {
                progress = percent
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.CINNAMON_BUN) {
                    progressSegments = listOf(
                        Notification.ProgressStyle.Segment(100)
                            .setSemanticStyle(Notification.SEMANTIC_STYLE_INFO)
                    )
                }
            }
        } else {
            builder.setProgress(100, percent, false)
        }
        manager.notify(TRANSFER_NOTIFICATION_ID, builder.build())
    }

    companion object {
        const val MAC_NAME = "MacBook Pro"
        private const val EXTRA_SCENE = "demo_scene"
        private const val EXTRA_THEME = "demo_theme"
        private const val EXTRA_STYLE = "demo_style"
        private const val EXTRA_PHOTO_MS = "demo_photo_ms"
        private const val TRANSFER_FILE = "Product Launch Film.mov"
        private const val TRANSFER_NOTIFICATION_ID = 2
        private const val MINUTE = 60_000L
        private const val HOUR = 60 * MINUTE
        private const val DAY = 24 * HOUR
        private const val MB = 1024L * 1024
        private const val GB = 1024L * MB
    }
}
