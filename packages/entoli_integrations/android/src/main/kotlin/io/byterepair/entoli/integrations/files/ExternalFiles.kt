package io.byterepair.entoli.integrations.files

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.webkit.MimeTypeMap
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import java.util.concurrent.Executors

// External Files on Android: folders picked with ACTION_OPEN_DOCUMENT_TREE,
// kept as tree URIs whose grant is made persistent. A tree is walked by
// display name, one folder's children at a time, since the Storage Access
// Framework addresses documents by id rather than by path. The picker
// answers through the activity; the rest runs off the main thread.
class ExternalFiles(private val context: Context) :
    ExternalFilesApi, PluginRegistry.ActivityResultListener {

    private var activity: ActivityPluginBinding? = null
    private var picking: ((Result<PickedFolderMessage?>) -> Unit)? = null
    // A few at once, so a slow download does not hold up listing a folder.
    private val io = Executors.newFixedThreadPool(4)
    private val main = Handler(Looper.getMainLooper())

    fun attach(binding: ActivityPluginBinding) {
        activity = binding
        binding.addActivityResultListener(this)
    }

    // A picker the activity took with it never answers: it is said as
    // cancelled, or the next pick would be refused as busy for good. A
    // rotation brings the activity back, and the answer reaches the new one.
    fun detach(forConfigChange: Boolean) {
        activity?.removeActivityResultListener(this)
        activity = null
        if (!forConfigChange) answerPick(Result.success(null))
    }

    override fun pick(callback: (Result<PickedFolderMessage?>) -> Unit) {
        if (picking != null) return callback(Result.failure(fault("busy")))
        val activity = activity?.activity ?: return callback(Result.failure(fault("no-screen")))
        picking = callback
        try {
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), PICK_REQUEST)
        } catch (e: Exception) {
            picking = null
            throw e
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_REQUEST) return false
        val tree = data?.data
        if (resultCode != Activity.RESULT_OK || data == null || tree == null) {
            answerPick(Result.success(null))
            return true
        }
        val callback = picking ?: return true
        picking = null
        // A provider may grant reading alone, and asking for more throws.
        val granted = data.flags and READ_WRITE
        background(callback) {
            context.contentResolver.takePersistableUriPermission(tree, granted)
            PickedFolderMessage(name = rootOf(tree).name, ref = tree.toString())
        }
        return true
    }

    private fun answerPick(answer: Result<PickedFolderMessage?>) {
        val callback = picking ?: return
        picking = null
        callback(answer)
    }

    override fun opens(ref: String, callback: (Result<Boolean>) -> Unit) = background(callback) {
        val tree = Uri.parse(ref)
        context.contentResolver.persistedUriPermissions.any { it.uri == tree } &&
            runCatching { rootOf(tree) }.isSuccess
    }

    override fun list(ref: String, path: List<String>, callback: (Result<List<ExternalEntryMessage>>) -> Unit) =
        background(callback) {
            val tree = Uri.parse(ref)
            val folder = find(tree, path) ?: throw fault("not-found")
            if (!folder.directory) throw fault("not-folder")
            childrenOf(tree, folder).map {
                ExternalEntryMessage(
                    name = it.name,
                    directory = it.directory,
                    size = it.size,
                    modifiedMs = it.modified,
                )
            }
        }

    override fun copyOut(ref: String, path: List<String>, localPath: String, callback: (Result<Unit>) -> Unit) =
        background(callback) {
            val file = find(Uri.parse(ref), path) ?: throw fault("not-found")
            if (file.directory) throw fault("is-folder")
            val input = context.contentResolver.openInputStream(file.uri) ?: throw fault("not-found")
            input.use { from -> File(localPath).outputStream().use { from.copyTo(it) } }
        }

    override fun copyIn(localPath: String, ref: String, path: List<String>, callback: (Result<Unit>) -> Unit) =
        background(callback) {
            val tree = Uri.parse(ref)
            val folder = path.dropLast(1).fold(rootOf(tree)) { parent, name -> folderIn(tree, parent, name) }
            val name = path.last()
            val existing = childrenOf(tree, folder).find { it.name == name }
            if (existing?.directory == true) throw fault("is-folder")
            val target = existing?.uri ?: create(folder, mimeOf(name), name)
            val output = context.contentResolver.openOutputStream(target, "wt") ?: throw fault("unreachable")
            output.use { to -> File(localPath).inputStream().use { it.copyTo(to) } }
        }

    // One document of a tree, as a query of it answers.
    private class Doc(
        val uri: Uri,
        val name: String,
        val directory: Boolean,
        val size: Long?,
        val modified: Long?,
    )

    private fun rootOf(tree: Uri): Doc {
        val id = DocumentsContract.getTreeDocumentId(tree)
        val uri = DocumentsContract.buildDocumentUriUsingTree(tree, id)
        return query(tree, uri).firstOrNull() ?: throw fault("unreachable")
    }

    private fun childrenOf(tree: Uri, folder: Doc): List<Doc> =
        query(tree, DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getDocumentId(folder.uri)))

    private fun find(tree: Uri, path: List<String>): Doc? =
        path.fold(rootOf(tree)) { doc, name ->
            if (!doc.directory) throw fault("not-folder")
            childrenOf(tree, doc).find { it.name == name } ?: return null
        }

    // The folder [name] in [parent], made where it is missing.
    private fun folderIn(tree: Uri, parent: Doc, name: String): Doc {
        val found = childrenOf(tree, parent).find { it.name == name }
        if (found != null) return if (found.directory) found else throw fault("not-folder")
        return query(tree, create(parent, Document.MIME_TYPE_DIR, name)).firstOrNull() ?: throw fault("unreachable")
    }

    private fun create(parent: Doc, mime: String, name: String): Uri =
        DocumentsContract.createDocument(context.contentResolver, parent.uri, mime, name)
            ?: throw fault("unreachable")

    private fun query(tree: Uri, uri: Uri): List<Doc> {
        val columns = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_SIZE,
            Document.COLUMN_LAST_MODIFIED,
        )
        val cursor = context.contentResolver.query(uri, columns, null, null, null) ?: throw fault("unreachable")
        return cursor.use {
            buildList {
                while (it.moveToNext()) {
                    val id = it.getString(0)
                    val directory = it.getString(2) == Document.MIME_TYPE_DIR
                    add(
                        Doc(
                            uri = DocumentsContract.buildDocumentUriUsingTree(tree, id),
                            name = it.getString(1),
                            directory = directory,
                            size = if (directory || it.isNull(3)) null else it.getLong(3),
                            modified = if (it.isNull(4)) null else it.getLong(4),
                        ),
                    )
                }
            }
        }
    }

    private fun mimeOf(name: String): String =
        MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
            ?: "application/octet-stream"

    private fun <T> background(callback: (Result<T>) -> Unit, work: () -> T) {
        io.execute {
            val answer = runCatching(work)
            main.post { callback(answer) }
        }
    }

    private fun fault(code: String) = ExternalFilesError(code)

    private companion object {
        const val PICK_REQUEST = 0x4649
        const val READ_WRITE = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
    }
}
