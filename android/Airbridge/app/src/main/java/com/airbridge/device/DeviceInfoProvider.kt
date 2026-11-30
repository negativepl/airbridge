package com.airbridge.device

import android.app.ActivityManager
import android.content.Context
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.Settings
import android.content.Intent
import android.content.IntentFilter
import com.airbridge.BuildConfig
import com.airbridge.protocol.DeviceInfo

/**
 * Czy dany status baterii (EXTRA_STATUS z ACTION_BATTERY_CHANGED) oznacza ładowanie.
 * Używamy statusu z broadcastu, bo `BatteryManager.isCharging` bywa niewiarygodne
 * na niektórych urządzeniach (np. Samsung zwraca false mimo statusu CHARGING).
 */
internal fun batteryStatusIsCharging(status: Int): Boolean =
    status == BatteryManager.BATTERY_STATUS_CHARGING ||
    status == BatteryManager.BATTERY_STATUS_FULL

/**
 * Collects device hardware/OS info for the macOS Home screen: exact (user-set)
 * name, storage, RAM, battery. Read-only; no special permissions needed.
 */
object DeviceInfoProvider {
    fun collect(context: Context): DeviceInfo {
        val name = exactName(context)

        // Internal data partition — what users think of as "phone storage".
        val stat = StatFs(Environment.getDataDirectory().path)
        val totalStorage = stat.blockCountLong * stat.blockSizeLong
        val freeStorage = stat.availableBlocksLong * stat.blockSizeLong

        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val mem = ActivityManager.MemoryInfo()
        am.getMemoryInfo(mem)

        val bm = context.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
        val battery = bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)

        // Stan ładowania ze sticky broadcastu (źródło prawdy zgodne z systemowym UI);
        // BatteryManager.isCharging bywa zawodne (Samsung zwraca false mimo CHARGING).
        val batteryStatus = context
            .registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            ?.getIntExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_UNKNOWN)
            ?: BatteryManager.BATTERY_STATUS_UNKNOWN
        val charging = batteryStatusIsCharging(batteryStatus)
        val chargeTimeMs: Long =
            // computeChargeTimeRemaining(): ms do pełna, lub -1 gdy nieznany.
            if (charging) bm.computeChargeTimeRemaining() else -1L

        return DeviceInfo(
            name = name,
            model = Build.MODEL,
            manufacturer = Build.MANUFACTURER.replaceFirstChar { it.uppercase() },
            androidVersion = Build.VERSION.RELEASE,
            sdkInt = Build.VERSION.SDK_INT,
            totalStorageBytes = totalStorage,
            freeStorageBytes = freeStorage,
            totalRamBytes = mem.totalMem,
            freeRamBytes = mem.availMem,
            batteryPercent = battery,
            batteryCharging = charging,
            chargeTimeRemainingMs = chargeTimeMs,
            appVersion = BuildConfig.VERSION_NAME,
            captureReady = canReachUserForCapture(context),
        ).let { info ->
            connectedWatchBattery(context)?.let { (watch, level) -> info.copy(wearableName = watch, wearableBattery = level) } ?: info
        }
    }

    /**
     * A watch connected to the phone and the battery it reports over Bluetooth,
     * read with the hidden but long-standing BluetoothDevice.getBatteryLevel()
     * (-1 when unknown or not connected). Only watches count, see [isWatch]:
     * a gamepad or a mouse that reports a battery must not show as a watch.
     */
    private fun connectedWatchBattery(context: Context): Pair<String, Int>? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            context.checkSelfPermission(android.Manifest.permission.BLUETOOTH_CONNECT) != android.content.pm.PackageManager.PERMISSION_GRANTED
        ) return null
        return try {
            val adapter = (context.getSystemService(Context.BLUETOOTH_SERVICE) as? android.bluetooth.BluetoothManager)?.adapter ?: return null
            val getter = android.bluetooth.BluetoothDevice::class.java.getMethod("getBatteryLevel")
            adapter.bondedDevices.orEmpty()
                .filter { isWatch(it) }
                .mapNotNull { d ->
                    val level = runCatching { getter.invoke(d) as Int }.getOrNull()
                    if (level != null && level in 0..100) (d.name ?: d.address) to level else null
                }
                .firstOrNull()
        } catch (e: Exception) {
            android.util.Log.w("DeviceInfoProvider", "connectedWatchBattery: $e")
            null
        }
    }

    /**
     * A watch by its Bluetooth class (major class Wearable, as most watches
     * declare) or, for watches that leave the class uncategorised (Pixel
     * Watch reports 0x1F00), by "Watch" in the name.
     */
    private fun isWatch(d: android.bluetooth.BluetoothDevice): Boolean = try {
        d.bluetoothClass?.majorDeviceClass == android.bluetooth.BluetoothClass.Device.Major.WEARABLE ||
            (d.name ?: "").contains("watch", ignoreCase = true)
    } catch (e: SecurityException) {
        // BLUETOOTH_CONNECT withdrawn since the device list was read.
        false
    }

    /**
     * A scan or photo asked for by the Mac needs the capture screen to open
     * from the background (display over other apps) or, failing that, a
     * notification the user can tap. Without either the request goes nowhere.
     */
    fun canReachUserForCapture(context: Context): Boolean =
        android.provider.Settings.canDrawOverlays(context) ||
            androidx.core.app.NotificationManagerCompat.from(context).areNotificationsEnabled()

    /**
     * The user-set device name (Settings → About → Device name) is usually the
     * marketing name ("Galaxy Z Fold7"), far friendlier than the Build.MODEL
     * codename. Fall back to manufacturer + model when unavailable.
     */
    private fun exactName(context: Context): String {
        // Settings.Global "device_name" is the user-set name (usually the
        // marketing name). Reading other settings like Secure "bluetooth_name"
        // throws SecurityException on newer Android, so don't.
        val global = runCatching {
            Settings.Global.getString(context.contentResolver, "device_name")
        }.getOrNull()
        return global?.takeIf { it.isNotBlank() }
            ?: "${Build.MANUFACTURER.replaceFirstChar { it.uppercase() }} ${Build.MODEL}"
    }
}
