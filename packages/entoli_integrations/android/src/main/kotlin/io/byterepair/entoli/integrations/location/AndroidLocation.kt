package io.byterepair.entoli.integrations.location

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Address
import android.location.Geocoder
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import kotlin.concurrent.thread

// The location integration over LocationManager, not Play services' fused
// client: a phone without Google's services still has a location. Every call
// arrives on the main looper and every answer is posted back to it.
class AndroidLocation(private val context: Context) :
    AndroidLocationApi, PluginRegistry.RequestPermissionsResultListener {

    private val main = Handler(Looper.getMainLooper())
    private var activity: ActivityPluginBinding? = null
    private val accessWaiters = mutableListOf<(Result<AndroidLocationAccess>) -> Unit>()

    fun attach(binding: ActivityPluginBinding) {
        activity = binding
        binding.addRequestPermissionsResultListener(this)
    }

    // A prompt the activity took with it never answers: its waiters are told,
    // or the next request would queue behind them for good.
    fun detach() {
        activity?.removeRequestPermissionsResultListener(this)
        activity = null
        answerWaiters(Result.failure(AndroidLocationError("no-activity", "Entoli left the screen before you answered.")))
    }

    // Android cannot say "denied for good" without asking: a request it will
    // no longer show answers at once, and onRequestPermissionsResult tells.
    override fun access(): AndroidLocationAccess =
        if (granted()) AndroidLocationAccess.GRANTED else AndroidLocationAccess.NOT_ASKED

    override fun requestAccess(callback: (Result<AndroidLocationAccess>) -> Unit) {
        if (granted()) return callback(Result.success(AndroidLocationAccess.GRANTED))
        val activity = activity?.activity
            ?: return callback(Result.failure(AndroidLocationError("no-activity", "Entoli is not on screen to ask.")))
        accessWaiters += callback
        // Both, so the user picks precise or approximate in one prompt.
        if (accessWaiters.size == 1) activity.requestPermissions(PERMISSIONS, REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CODE) return false
        answerWaiters(Result.success(answerTo(grantResults)))
        return true
    }

    // A first refusal leaves the prompt askable, which the rationale flag
    // says; a second is the system's settings to undo. A prompt dismissed
    // without a choice reads the same as the second, so the first refusal
    // is remembered to tell the two apart.
    private fun answerTo(grantResults: IntArray): AndroidLocationAccess {
        if (granted()) return AndroidLocationAccess.GRANTED
        if (grantResults.isEmpty()) return AndroidLocationAccess.NOT_ASKED
        val askable = activity?.activity?.shouldShowRequestPermissionRationale(
            Manifest.permission.ACCESS_COARSE_LOCATION,
        ) == true
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (askable) {
            prefs.edit().putBoolean(REFUSED_ONCE, true).apply()
            return AndroidLocationAccess.NOT_ASKED
        }
        return if (prefs.getBoolean(REFUSED_ONCE, false)) AndroidLocationAccess.DENIED else AndroidLocationAccess.NOT_ASKED
    }

    private fun answerWaiters(answer: Result<AndroidLocationAccess>) {
        val waiters = accessWaiters.toList()
        accessWaiters.clear()
        waiters.forEach { it(answer) }
    }

    override fun openSystemSettings() {
        val intent = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", context.packageName, null),
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    }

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
            placeOf(location) { place ->
                callback(
                    Result.success(
                        AndroidLocationFix(
                            latitude = location.latitude,
                            longitude = location.longitude,
                            accuracyMeters = if (location.hasAccuracy()) location.accuracy.toDouble() else null,
                            place = place,
                        ),
                    ),
                )
            }
        }
    }

    private fun granted(): Boolean = PERMISSIONS.any {
        context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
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

    // The town, region and country, where the device has a geocoder. A place
    // that cannot be named is left out rather than failing the reading.
    private fun placeOf(location: Location, done: (String?) -> Unit) {
        if (!Geocoder.isPresent()) return done(null)
        val geocoder = Geocoder(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            geocoder.getFromLocation(location.latitude, location.longitude, 1, object : Geocoder.GeocodeListener {
                override fun onGeocode(addresses: MutableList<Address>) {
                    main.post { done(describe(addresses.firstOrNull())) }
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
            main.post { done(describe(address)) }
        }
    }

    private fun describe(address: Address?): String? {
        if (address == null) return null
        return listOfNotNull(address.locality ?: address.subAdminArea, address.adminArea, address.countryName)
            .filter { it.isNotEmpty() }
            .distinct()
            .joinToString(", ")
            .ifEmpty { null }
    }

    private companion object {
        val PERMISSIONS = arrayOf(
            Manifest.permission.ACCESS_FINE_LOCATION,
            Manifest.permission.ACCESS_COARSE_LOCATION,
        )

        const val TAG = "location"
        const val PREFS = "entoli_integrations"
        const val REFUSED_ONCE = "location_refused_once"

        // Apart from MainActivity's notification request, which is 0.
        const val REQUEST_CODE = 0x10C4
        const val FIX_TIMEOUT_MS = 30_000L
    }
}
