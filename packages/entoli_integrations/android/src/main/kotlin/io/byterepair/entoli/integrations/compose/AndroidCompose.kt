package io.byterepair.entoli.integrations.compose

import android.content.Context
import android.content.Intent
import android.net.Uri

// Drafts handed to the app that sends them, over ACTION_SENDTO: the user
// finishes and sends from there, and nothing comes back.
class AndroidCompose(private val context: Context) : AndroidComposeApi {

    override fun canEmail(): Boolean = resolves(Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:")))

    override fun canText(): Boolean = resolves(Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:")))

    override fun email(to: List<String>, cc: List<String>, bcc: List<String>, subject: String, body: String) {
        start(
            Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:"))
                .putExtra(Intent.EXTRA_EMAIL, to.toTypedArray())
                .putExtra(Intent.EXTRA_CC, cc.toTypedArray())
                .putExtra(Intent.EXTRA_BCC, bcc.toTypedArray())
                .putExtra(Intent.EXTRA_SUBJECT, subject)
                .putExtra(Intent.EXTRA_TEXT, body),
        )
    }

    override fun text(recipients: List<String>, body: String) {
        start(
            Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:${Uri.encode(recipients.joinToString(";"))}"))
                .putExtra("sms_body", body),
        )
    }

    private fun resolves(intent: Intent) = intent.resolveActivity(context.packageManager) != null

    private fun start(intent: Intent) {
        if (!resolves(intent)) throw AndroidComposeError("no-app", "No app on this device takes the draft.")
        context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
