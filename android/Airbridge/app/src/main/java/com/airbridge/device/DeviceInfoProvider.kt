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
import com.airbridge.protocol.PhoneAccessory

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
            val accessories = batteryAccessories(context)
            val watch = accessories?.firstOrNull { it.type == "watch" }
            info.copy(wearableName = watch?.name, wearableBattery = watch?.battery, accessories = accessories,
                accessoriesBlocked = !maySeeBluetoothDevices(context))
        }
    }

    /**
     * The devices connected to the phone that report a battery, read with the
     * hidden but long-standing BluetoothDevice.getBatteryLevel(): it returns a
     * negative number for a device that is not connected or does not say.
     */
    private fun batteryAccessories(context: Context): List<PhoneAccessory>? {
        if (!maySeeBluetoothDevices(context)) return null
        return try {
            val adapter = (context.getSystemService(Context.BLUETOOTH_SERVICE) as? android.bluetooth.BluetoothManager)?.adapter ?: return null
            val getter = android.bluetooth.BluetoothDevice::class.java.getMethod("getBatteryLevel")
            accessories(adapter.bondedDevices.orEmpty().map { device ->
                val name = device.name?.takeIf { it.isNotBlank() } ?: "Bluetooth"
                BondedDevice(
                    address = device.address,
                    name = name,
                    type = accessoryType(device.bluetoothClass?.deviceClass ?: 0, name),
                    isLeOnly = device.type == android.bluetooth.BluetoothDevice.DEVICE_TYPE_LE,
                    battery = runCatching { getter.invoke(device) as Int }.getOrNull()?.takeIf { it in 0..100 },
                )
            })
        } catch (e: Exception) {
            // Also BLUETOOTH_CONNECT withdrawn since it was checked.
            android.util.Log.w("DeviceInfoProvider", "batteryAccessories: $e")
            null
        }
    }

    private fun maySeeBluetoothDevices(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            context.checkSelfPermission(android.Manifest.permission.BLUETOOTH_CONNECT) == android.content.pm.PackageManager.PERMISSION_GRANTED

    internal data class BondedDevice(
        val address: String, val name: String, val type: String, val isLeOnly: Boolean, val battery: Int?,
    )

    /**
     * One accessory per device the user would count. LE Audio earbuds are
     * paired as several devices under one name (see HeadphoneManager): they
     * are one here too, with the id of their classic address, whichever of
     * them is connected, and the battery of the emptier bud.
     */
    internal fun accessories(bonded: List<BondedDevice>): List<PhoneAccessory> =
        bonded.groupBy { if (it.type == "headphones") "headphones:${it.name}" else it.address }.values
            .mapNotNull { members ->
                val battery = members.mapNotNull { it.battery }.minOrNull() ?: return@mapNotNull null
                val main = members.minWith(compareBy({ it.isLeOnly }, { it.address }))
                PhoneAccessory(accessoryId(main.address), main.name, main.type, battery)
            }
            // The paired set has no order of its own, and the Mac's list must not jump around.
            .sortedWith(compareBy({ it.type != "watch" }, { it.name.lowercase() }, { it.id }))

    /** The same for a device every time, without giving its address away. */
    internal fun accessoryId(address: String): String =
        java.security.MessageDigest.getInstance("SHA-256").digest("airbridge-accessory:$address".toByteArray())
            .take(12).joinToString("") { "%02x".format(it) }

    /**
     * What a device is, by its Bluetooth class. Watches come first and also by
     * name: Pixel Watch leaves its class uncategorised (0x1F00).
     */
    internal fun accessoryType(deviceClass: Int, name: String): String {
        val major = deviceClass and 0x1F00
        return when {
            major == 0x0700 || name.contains("watch", ignoreCase = true) -> "watch"
            major == 0x0400 -> when (deviceClass) {
                0x0408, 0x0420 -> "car"
                0x0414, 0x0428 -> "speaker"
                else -> "headphones"
            }
            major == 0x0500 -> when {
                deviceClass and 0x40 != 0 -> "keyboard"
                deviceClass and 0x80 != 0 -> "mouse"
                deviceClass and 0x3C == 0x04 || deviceClass and 0x3C == 0x08 -> "gamepad"
                else -> "other"
            }
            else -> "other"
        }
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
