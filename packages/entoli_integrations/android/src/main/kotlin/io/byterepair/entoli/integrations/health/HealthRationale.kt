package io.byterepair.entoli.integrations.health

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle

// Health Connect opens this from its permission screen to show why the app
// asks, and refuses to show that screen to an app without one: it hands the
// privacy policy to the browser and goes.
class HealthRationale : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(POLICY)))
        finish()
    }

    private companion object {
        const val POLICY = "https://byterepair.io/products/entoli/privacy-policy/"
    }
}
