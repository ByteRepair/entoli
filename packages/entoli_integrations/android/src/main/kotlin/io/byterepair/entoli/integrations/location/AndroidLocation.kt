package io.byterepair.entoli.integrations.location

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Address
import android.location.Geocoder
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.byterepair.entoli.integrations.permission.RuntimePermission
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import kotlin.concurrent.thread

// The location integration over LocationManager, not Play services' fused
// client: a phone without Google's services still has a location. Every call
// arrives on the main looper and every answer is posted back to it.
class AndroidLocation(private val context: Context) : AndroidLocationApi {

    private val main = Handler(Looper.getMainLooper())

    // Both, so the user picks precise or approximate in one prompt.
    private val permission = RuntimePermission(
        context,
        arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
        needsAll = false,
        rationale = Manifest.permission.ACCESS_COARSE_LOCATION,
        // Apart from MainActivity's notification request, which is 0.
        requestCode = 0x10C4,
        refusedKey = "location_refused_once",
    )

    fun attach(binding: ActivityPluginBinding) = permission.attach(binding)

    fun detach(forConfigChange: Boolean) = permission.detach(forConfigChange)

    override fun access(): AndroidLocationAccess = wire(permission.access())

    override fun requestAccess(callback: (Result<AndroidLocationAccess>) -> Unit) {
        permission.request { access ->
            callback(
                if (access == null) {
                    Result.failure(AndroidLocationError("no-activity", "Entoli is not on screen to ask."))
                } else {
                    Result.success(wire(access))
                },
            )
        }
    }

    override fun openSystemSettings() = RuntimePermission.openAppSettings(context)

    override fun current(callback: (Result<AndroidLocationFix>) -> Unit) {
        if (!granted()) {
            return callback(Result.failure(AndroidLocationError("denied", "Location access is off for Entoli.")))
        }
        val manager = context.getSystemService(LocationManager::class.java)
        val provider = providerOf(manager)
            ?: return callback(Result.failure(AndroidLocationError("off", "Location is turned off on this device.")))
        fix(manager, provider) { location ->
            if (location == null) {
                callback(Result.failure(AndroidLocationError("no-fix", "The device could not find its location.")))
                return@fix
            }
            addressOf(location) { address ->
                callback(
                    Result.success(
                        AndroidLocationFix(
                            latitude = location.latitude,
                            longitude = location.longitude,
                            accuracyMeters = if (location.hasAccuracy()) location.accuracy.toDouble() else null,
                            city = address?.locality ?: address?.subAdminArea,
                            region = address?.adminArea,
                            country = address?.countryName,
                        ),
                    ),
                )
            }
        }
    }

    private fun granted(): Boolean = permission.granted()

    private fun wire(access: RuntimePermission.Access): AndroidLocationAccess = when (access) {
        RuntimePermission.Access.GRANTED -> AndroidLocationAccess.GRANTED
        RuntimePermission.Access.NOT_ASKED -> AndroidLocationAccess.NOT_ASKED
        RuntimePermission.Access.DENIED -> AndroidLocationAccess.DENIED
    }

    // The fused provider where there is one; GPS only with precise access,
    // which an approximate grant does not give.
    private fun providerOf(manager: LocationManager): String? {
        val candidates = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) add(LocationManager.FUSED_PROVIDER)
            add(LocationManager.NETWORK_PROVIDER)
            if (context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED) {
                add(LocationManager.GPS_PROVIDER)
            }
        }
        return candidates.firstOrNull { it in manager.allProviders && manager.isProviderEnabled(it) }
    }

    // One fresh reading, or the last one known where none comes in time.
    @SuppressLint("MissingPermission") // current() checked granted() first.
    private fun fix(manager: LocationManager, provider: String, done: (Location?) -> Unit) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            manager.getCurrentLocation(provider, null, context.mainExecutor) { location ->
                done(location ?: manager.getLastKnownLocation(provider))
            }
            return
        }
        var answered = false
        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                if (answered) return
                answered = true
                done(location)
            }

            // Abstract before API 30: a listener without them is an
            // AbstractMethodError on an older phone.
            @Deprecated("Deprecated in API 29")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) {}
        }
        @Suppress("DEPRECATION")
        manager.requestSingleUpdate(provider, listener, Looper.getMainLooper())
        main.postDelayed({
            if (answered) return@postDelayed
            answered = true
            manager.removeUpdates(listener)
            done(manager.getLastKnownLocation(provider))
        }, FIX_TIMEOUT_MS)
    }

    // The address, where the device has a geocoder. A place that cannot be
    // named is left out rather than failing the reading.
    private fun addressOf(location: Location, done: (Address?) -> Unit) {
        if (!Geocoder.isPresent()) return done(null)
        val geocoder = Geocoder(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            geocoder.getFromLocation(location.latitude, location.longitude, 1, object : Geocoder.GeocodeListener {
                override fun onGeocode(addresses: MutableList<Address>) {
                    main.post { done(addresses.firstOrNull()) }
                }

                override fun onError(errorMessage: String?) {
                    Log.w(TAG, "the place could not be named: $errorMessage")
                    main.post { done(null) }
                }
            })
            return
        }
        thread {
            val address = try {
                @Suppress("DEPRECATION")
                geocoder.getFromLocation(location.latitude, location.longitude, 1)?.firstOrNull()
            } catch (e: Exception) {
                Log.w(TAG, "the place could not be named: ${e.javaClass.simpleName}")
                null
            }
            main.post { done(address) }
        }
    }

    private companion object {
        const val TAG = "location"
        const val FIX_TIMEOUT_MS = 30_000L
    }
}
