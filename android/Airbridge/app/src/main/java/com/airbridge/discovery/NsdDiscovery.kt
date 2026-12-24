package com.airbridge.discovery

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
import android.util.Log

class NsdDiscovery(private val context: Context) {

    companion object {
        private const val TAG = "NsdDiscovery"
        private const val SERVICE_TYPE = "_airbridge._tcp."
        private const val RESOLVE_RETRY_MS = 500L
        private const val MAX_RESOLVE_ATTEMPTS = 10
    }

    var onServiceFound: ((host: String, port: Int, deviceName: String, httpPort: Int, fingerprint: String, certFingerprint: String, mirrorPort: Int?) -> Unit)? = null
    var onServiceLost: (() -> Unit)? = null

    // Lifecycle state. All transitions happen under the NsdDiscovery lock —
    // NsdManager delivers listener callbacks on its own internal thread, while
    // start/stop/restart may arrive from the main thread or a socket thread.
    private var isDiscovering = false   // between onDiscoveryStarted and stop completion
    private var isStopping = false      // stopServiceDiscovery() sent, waiting for its callback
    private var pendingStart = false    // start requested while a stop is still in flight

    // NsdManager requires a distinct DiscoveryListener instance per
    // discoverServices() call — a stopped listener cannot be reused. We create
    // a fresh one on each startDiscovery() so discovery can be restarted (e.g.
    // after a Wi-Fi change) to find the peer on the new network. The listener
    // stays "active" until its stop actually completes, so late callbacks from
    // an already-replaced listener can be recognized and ignored.
    private var activeListener: NsdManager.DiscoveryListener? = null

    private val mainHandler = Handler(Looper.getMainLooper())

    private val nsdManager: NsdManager by lazy {
        context.getSystemService(Context.NSD_SERVICE) as NsdManager
    }

    // Without a held multicast lock, Android drops inbound multicast (including
    // mDNS responses) once the app is backgrounded or the device dozes — so a
    // discovery started while the screen is off can sit forever without ever
    // seeing the Mac. Held while a discovery runs (kept across restart()) and
    // released as soon as a real stop is requested. The lock also makes every
    // multicast packet on the network wake the CPU, so it must never be held
    // for long: DiscoveryScheduler runs discovery only in short windows.
    private val multicastLock: WifiManager.MulticastLock by lazy {
        (context.getSystemService(Context.WIFI_SERVICE) as WifiManager)
            .createMulticastLock("airbridge-nsd")
            .apply { setReferenceCounted(false) }
    }

    private fun acquireMulticastLock() {
        try {
            if (!multicastLock.isHeld) multicastLock.acquire()
        } catch (e: Exception) {
            Log.w(TAG, "Multicast lock acquire failed", e)
        }
    }

    private fun releaseMulticastLock() {
        try {
            if (multicastLock.isHeld) multicastLock.release()
        } catch (e: Exception) {
            Log.w(TAG, "Multicast lock release failed", e)
        }
    }

    // NsdManager.resolveService() is deprecated in API 34 in favour of
    // registerServiceInfoCallback(), which does not exist below API 34. With minSdk 29
    // the deprecated resolve is the only path that works across all supported versions.
    @Suppress("DEPRECATION")
    private fun createDiscoveryListener() = object : NsdManager.DiscoveryListener {
        override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
            Log.e(TAG, "Discovery start failed: error $errorCode")
            synchronized(this@NsdDiscovery) {
                // NsdManager delivers nothing further for this listener.
                if (this === activeListener) {
                    activeListener = null
                    isDiscovering = false
                    isStopping = false
                    releaseMulticastLock()
                }
            }
        }

        override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
            Log.e(TAG, "Discovery stop failed: error $errorCode")
            finishStop(this)
        }

        override fun onDiscoveryStarted(serviceType: String) {
            synchronized(this@NsdDiscovery) {
                if (this !== activeListener) return
                isDiscovering = true
            }
            Log.d(TAG, "Discovery started for $serviceType")
        }

        override fun onDiscoveryStopped(serviceType: String) {
            Log.d(TAG, "Discovery stopped for $serviceType")
            finishStop(this)
        }

        override fun onServiceFound(serviceInfo: NsdServiceInfo) {
            synchronized(this@NsdDiscovery) {
                // A replaced (or stopping) listener can still deliver finds for
                // a moment — acting on them would double-connect to the Mac.
                if (this !== activeListener || isStopping) {
                    Log.d(TAG, "Ignoring onServiceFound from stale listener: ${serviceInfo.serviceName}")
                    return
                }
            }
            Log.d(TAG, "Service found: ${serviceInfo.serviceName}")
            resolve(serviceInfo, this)
        }

        override fun onServiceLost(serviceInfo: NsdServiceInfo) {
            synchronized(this@NsdDiscovery) {
                if (this !== activeListener) return
            }
            Log.d(TAG, "Service lost: ${serviceInfo.serviceName}")
            onServiceLost?.invoke()
        }
    }

    @Suppress("DEPRECATION") // see createDiscoveryListener
    private fun resolve(serviceInfo: NsdServiceInfo, owner: NsdManager.DiscoveryListener, attempt: Int = 1) {
        nsdManager.resolveService(serviceInfo, createResolveListener(owner, attempt))
    }

    // NsdServiceInfo.host is deprecated in API 34 in favour of getHostAddresses(), which
    // does not exist below API 34. With minSdk 29 the deprecated accessor is the only one
    // available across all supported versions.
    @Suppress("DEPRECATION")
    private fun createResolveListener(owner: NsdManager.DiscoveryListener, attempt: Int) = object : NsdManager.ResolveListener {
        override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
            Log.e(TAG, "Resolve failed for ${serviceInfo.serviceName}: error $errorCode (attempt $attempt)")
            // Older Android resolves one service at a time. With two Macs on the
            // network the second find was refused, and a find comes only once.
            if (errorCode != NsdManager.FAILURE_ALREADY_ACTIVE || attempt >= MAX_RESOLVE_ATTEMPTS) return
            mainHandler.postDelayed({
                val current = synchronized(this@NsdDiscovery) { owner === activeListener && !isStopping }
                if (current) resolve(serviceInfo, owner, attempt + 1)
            }, RESOLVE_RETRY_MS)
        }

        override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
            synchronized(this@NsdDiscovery) {
                // A resolve can complete after the discovery that requested it
                // was stopped/replaced (network change) — drop it; the fresh
                // discovery will resolve the peer on the current network.
                if (owner !== activeListener) {
                    Log.d(TAG, "Ignoring resolve result from stale discovery: ${serviceInfo.serviceName}")
                    return
                }
            }
            // Prefer IPv4: the Mac advertises A and AAAA records and the resolver
            // sometimes surfaces an IPv6 link-local first, which cannot be put in
            // a URL (zone id) and used to crash the connect path. IPv6 is only a
            // fallback when no IPv4 address was resolved at all.
            val addresses =
                if (android.os.Build.VERSION.SDK_INT >= 34) serviceInfo.hostAddresses
                else @Suppress("DEPRECATION") listOfNotNull(serviceInfo.host)
            val address = addresses.firstOrNull { it is java.net.Inet4Address }
                ?: addresses.firstOrNull()
                ?: return
            val host = address.hostAddress ?: return
            val port = serviceInfo.port
            val name = serviceInfo.serviceName ?: "Mac"
            val httpPortStr = serviceInfo.attributes["http_port"]?.let { String(it, Charsets.UTF_8) }
            val httpPort = httpPortStr?.toIntOrNull() ?: 8766
            val mirrorPortStr = serviceInfo.attributes["mirror_port"]?.let { String(it, Charsets.UTF_8) }
            val mirrorPort = mirrorPortStr?.toIntOrNull()
            val fingerprint = serviceInfo.attributes["pk_fingerprint"]?.let { String(it, Charsets.UTF_8) } ?: ""
            val certFingerprint = serviceInfo.attributes["cert_fingerprint"]?.let { String(it, Charsets.UTF_8) } ?: ""
            Log.d(TAG, "Service resolved: $name at $host:$port (httpPort=$httpPort, mirrorPort=$mirrorPort, fp=${fingerprint.take(16)}..., certFp=${certFingerprint.take(16)}...)")
            onServiceFound?.invoke(host, port, name, httpPort, fingerprint, certFingerprint, mirrorPort)
        }
    }

    // Calling into NsdManager while holding the NsdDiscovery lock — on the
    // thread of its own callbacks, no less — is a fragile, potentially
    // deadlock-prone window. Lock-held helpers therefore only mutate state and
    // return which NsdManager call to make; the call itself runs after the
    // lock is released. The listener instance is created under the lock and
    // passed out, so the unlocked call targets exactly the instance the lock
    // approved even if state changes in between.
    private sealed interface NsdCall {
        class Start(val listener: NsdManager.DiscoveryListener) : NsdCall
        class Stop(val listener: NsdManager.DiscoveryListener) : NsdCall
        object None : NsdCall
    }

    // Decisions are NsdManager calls that must reach NsdManager in the order
    // they were made. Executing each decision right after releasing the lock
    // is not enough: between the unlock and the call, another thread can take
    // the lock, decide, and execute first — e.g. a Start decided by finishStop
    // could be overtaken by a Stop for the same listener, leaving a ghost
    // discovery running with the class state already cleared. So decisions are
    // appended to a FIFO queue under the state lock, and a single drainer
    // (guarded by isPerforming) executes them outside the lock in order.
    private val pendingCalls = ArrayDeque<NsdCall>()
    private var isPerforming = false

    /** Must be called with the NsdDiscovery lock held. */
    private fun enqueueLocked(call: NsdCall) {
        if (call != NsdCall.None) pendingCalls.addLast(call)
    }

    /**
     * Executes queued NsdManager calls in FIFO order. Must be called WITHOUT
     * the lock held. Only one thread drains at a time; others return
     * immediately and the active drainer picks up whatever they enqueued.
     */
    private fun drainCalls() {
        var call = synchronized(this) {
            if (isPerforming) return // an active drainer will execute our entry
            val next = pendingCalls.removeFirstOrNull() ?: return
            isPerforming = true
            next
        }
        // The normal exit clears isPerforming atomically with the empty-queue
        // check; clearing it again in `finally` could race a drainer that took
        // over in between and strand its queue entry, so the finally fires
        // only when the loop exits exceptionally (executeCall guards against
        // Exceptions itself, but Errors would otherwise kill the drainer for
        // the rest of the process lifetime).
        var completedNormally = false
        try {
            while (true) {
                executeCall(call)
                call = synchronized(this) {
                    val next = pendingCalls.removeFirstOrNull()
                    if (next == null) {
                        isPerforming = false
                        completedNormally = true
                        return
                    }
                    next
                }
            }
        } finally {
            if (!completedNormally) {
                synchronized(this) { isPerforming = false }
            }
        }
    }

    /** Performs a single NsdManager call. Must be called WITHOUT the lock held. */
    private fun executeCall(call: NsdCall) {
        when (call) {
            is NsdCall.Start ->
                try {
                    nsdManager.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, call.listener)
                } catch (e: Exception) {
                    Log.e(TAG, "Error starting discovery", e)
                    // The start never reached NsdManager, so no callback will
                    // ever arrive for this listener — clear it from the class
                    // state so future starts aren't skipped as "already
                    // running". finishStop also dispatches a pendingStart;
                    // its drainCalls sees isPerforming and bails, so the drain
                    // loop we are already inside executes it next, in order.
                    finishStop(call.listener)
                }
            is NsdCall.Stop ->
                try {
                    nsdManager.stopServiceDiscovery(call.listener)
                } catch (e: Exception) {
                    Log.e(TAG, "Error stopping discovery", e)
                    // The stop request never reached NsdManager — complete the
                    // cycle here so a pending restart isn't stuck forever.
                    // finishStop enqueues any follow-up Start; its drainCalls
                    // sees isPerforming and bails, so the drain loop we are
                    // already inside executes it next, still in FIFO order.
                    finishStop(call.listener)
                }
            NsdCall.None -> Unit
        }
    }

    fun startDiscovery() {
        synchronized(this) { enqueueLocked(startLocked()) }
        drainCalls()
    }

    fun stopDiscovery() {
        synchronized(this) {
            pendingStart = false
            enqueueLocked(stopLocked())
            // Released now rather than when NsdManager confirms the stop: if
            // that callback never arrives, the lock (and the wakeups it
            // causes) must not outlive the discovery. A later start takes it
            // again under this same lock, so the order of calls decides.
            releaseMulticastLock()
        }
        drainCalls()
    }

    /**
     * Restart discovery with a fresh listener — used after a network change.
     * The new discovery starts only after NsdManager confirms the old one has
     * stopped (onDiscoveryStopped / onStopDiscoveryFailed); starting earlier
     * would let the old listener race the new one with duplicate finds.
     */
    fun restart() {
        synchronized(this) {
            pendingStart = true
            enqueueLocked(stopLocked())
        }
        drainCalls()
    }

    /** Must be called with the NsdDiscovery lock held. */
    private fun startLocked(): NsdCall {
        if (isStopping) {
            // The previous discovery is still shutting down — starting now
            // would run two discoveries in parallel and the old listener could
            // keep delivering onServiceFound. Defer until the stop completes.
            Log.d(TAG, "Stop still in flight — deferring discovery start")
            pendingStart = true
            return NsdCall.None
        }
        if (activeListener != null) {
            Log.d(TAG, "Discovery already running — skipping")
            return NsdCall.None
        }
        val listener = createDiscoveryListener()
        activeListener = listener
        acquireMulticastLock()
        return NsdCall.Start(listener)
    }

    /** Must be called with the NsdDiscovery lock held. */
    private fun stopLocked(): NsdCall {
        val listener = activeListener
        if (listener == null) {
            // Nothing to stop — if a (re)start was requested, run it now.
            if (pendingStart) {
                pendingStart = false
                return startLocked()
            }
            return NsdCall.None
        }
        if (isStopping) return NsdCall.None // stop already in flight; pendingStart applies when it completes
        isStopping = true
        return NsdCall.Stop(listener)
    }

    /** Completes a stop cycle for [listener]; calls from stale listeners are no-ops. */
    private fun finishStop(listener: NsdManager.DiscoveryListener) {
        synchronized(this) { enqueueLocked(finishStopLocked(listener)) }
        drainCalls()
    }

    /** Must be called with the NsdDiscovery lock held. */
    private fun finishStopLocked(listener: NsdManager.DiscoveryListener): NsdCall {
        if (listener !== activeListener) return NsdCall.None
        activeListener = null
        isDiscovering = false
        isStopping = false
        if (pendingStart) {
            pendingStart = false
            return startLocked() // keeps the multicast lock held across restart
        }
        releaseMulticastLock()
        return NsdCall.None
    }
}
