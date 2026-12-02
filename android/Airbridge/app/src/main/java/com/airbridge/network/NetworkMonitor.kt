package com.airbridge.network

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.Looper
import android.util.Log

/**
 * Watches the device's default network and reports when it switches to a
 * different network (e.g. moving from work Wi-Fi to home Wi-Fi). The first
 * network seen after [start] is treated as the baseline and does NOT trigger a
 * change callback — only a switch to a genuinely different [Network] does.
 *
 * All callbacks — including [onNetworkChanged] — are delivered on the main
 * thread (the callback is registered with a main-looper Handler). Without it,
 * ConnectivityManager would invoke them on a binder thread, and the service's
 * reaction touches NsdManager and WebSocketClient state.
 */
class NetworkMonitor(
    context: Context,
    private val onNetworkChanged: () -> Unit,
    /** A Wi-Fi or Ethernet network came up (it need not be the default one). */
    private val onLocalNetworkAvailable: () -> Unit = {},
) {
    companion object {
        private const val TAG = "NetworkMonitor"
    }

    private val connectivityManager =
        context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    private var currentNetwork: Network? = null
    private var hasBaseline = false

    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            val previous = currentNetwork
            currentNetwork = network
            // The first network seen is the baseline (discovery is already
            // running at startup). Any later switch to a different network —
            // including one that arrives after a brief drop — triggers a refresh.
            if (!hasBaseline) {
                hasBaseline = true
                return
            }
            if (previous != network) {
                Log.d(TAG, "Default network changed ($previous -> $network)")
                onNetworkChanged()
            }
        }

        override fun onLost(network: Network) {
            if (network == currentNetwork) {
                currentNetwork = null
            }
        }
    }

    // Wi-Fi and Ethernet networks, whether or not they are the default and
    // whether or not they reach the internet: a home LAN without internet
    // still has the Mac on it, while cellular never does.
    private val localNetworks = mutableSetOf<Network>()

    /**
     * Whether the phone is on a network the Mac could be on. Before the first
     * callback it is unknown and reported as true, so nothing is skipped.
     */
    @Volatile
    var hasLocalNetwork: Boolean = true
        private set

    private val localCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            localNetworks += network
            hasLocalNetwork = true
            onLocalNetworkAvailable()
        }

        override fun onLost(network: Network) {
            localNetworks -= network
            hasLocalNetwork = localNetworks.isNotEmpty()
        }
    }

    fun start() {
        val handler = Handler(Looper.getMainLooper())
        try {
            connectivityManager.registerDefaultNetworkCallback(callback, handler)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to register network callback", e)
        }
        try {
            val request = NetworkRequest.Builder()
                .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
                .build()
            // Until the callbacks arrive (a moment later, on the main
            // thread), go by the default network. A local network that is not
            // the default (Wi-Fi without internet) is reported by onAvailable,
            // which also asks for a discovery window.
            hasLocalNetwork = connectivityManager.getNetworkCapabilities(connectivityManager.activeNetwork)
                ?.let { it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || it.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) }
                ?: false
            connectivityManager.registerNetworkCallback(request, localCallback, handler)
        } catch (e: Exception) {
            hasLocalNetwork = true
            Log.e(TAG, "Failed to register local network callback", e)
        }
    }

    fun stop() {
        try {
            connectivityManager.unregisterNetworkCallback(callback)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to unregister network callback", e)
        }
        try {
            connectivityManager.unregisterNetworkCallback(localCallback)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to unregister local network callback", e)
        }
        localNetworks.clear()
        hasLocalNetwork = true
        currentNetwork = null
        hasBaseline = false
    }
}
