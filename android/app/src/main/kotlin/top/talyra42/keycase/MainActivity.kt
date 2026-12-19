package top.talyra42.keycase

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import androidx.documentfile.provider.DocumentFile
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * 唯一的原生桥入口。Flutter 侧只有 [NativeBridge] 一个 MethodChannel。
 *
 * 处理四件事：截屏保护、Keystore 包裹的 vault key、备份目录选择与写入、
 * 以及通过系统「新建文档」选择器导出加密容器。
 *
 * 必须继承 FlutterFragmentActivity：local_auth 的 BiometricPrompt 依赖
 * FragmentActivity，用 FlutterActivity 会直接抛异常、表现为「指纹验证未通过」。
 */
class MainActivity : FlutterFragmentActivity() {
    private var pendingFolderResult: MethodChannel.Result? = null
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveBytes: ByteArray? = null
    private var pendingImportResult: MethodChannel.Result? = null
    private val ioExecutor: ExecutorService = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecureScreen" -> {
                        val enabled = call.arguments as? Boolean ?: false
                        runOnUiThread { applySecureFlag(enabled) }
                        result.success(null)
                    }

                    "storeVaultKey" -> {
                        val key = call.argument<ByteArray>("key")
                        val vaultId = call.argument<String>("vaultId")
                        if (key == null || vaultId == null) {
                            result.error("bad_arguments", "key/vaultId required", null)
                        } else {
                            result.success(VaultKeyStore.store(this, key, vaultId))
                        }
                    }

                    "readVaultKey" -> {
                        val vaultId = call.argument<String>("vaultId")
                        if (vaultId == null) {
                            result.error("bad_arguments", "vaultId required", null)
                        } else {
                            result.success(VaultKeyStore.read(this, vaultId))
                        }
                    }

                    "clearVaultKey" -> {
                        VaultKeyStore.clear(this)
                        result.success(null)
                    }

                    "pickBackupFolder" -> pickBackupFolder(result)

                    "pickImportFile" -> pickImportFile(result)

                    "releaseBackupFolder" -> {
                        val dirUri = call.argument<String>("dirUri")
                        if (dirUri != null) releaseBackupFolder(dirUri)
                        result.success(null)
                    }

                    "openAppSettings" -> {
                        try {
                            startActivity(
                                Intent(
                                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    Uri.parse("package:$packageName"),
                                ),
                            )
                        } catch (error: Exception) {
                            Log.w(TAG, "open app settings failed", error)
                        }
                        result.success(null)
                    }

                    "writeBackupFile" -> {
                        val dirUri = call.argument<String>("dirUri")
                        val name = call.argument<String>("name")
                        val bytes = call.argument<ByteArray>("bytes")
                        if (dirUri == null || name == null || bytes == null) {
                            result.error("bad_arguments", "dirUri/name/bytes required", null)
                        } else {
                            ioExecutor.execute {
                                val ok = writeBackup(dirUri, name, bytes)
                                replyOnMain(result) { it.success(ok) }
                            }
                        }
                    }

                    "saveBackupFile" -> {
                        val name = call.argument<String>("name")
                        val bytes = call.argument<ByteArray>("bytes")
                        if (name == null || bytes == null) {
                            result.error("bad_arguments", "name/bytes required", null)
                        } else {
                            saveBackupFile(name, bytes, result)
                        }
                    }

                    "listBackupFiles" -> {
                        val dirUri = call.argument<String>("dirUri")
                        if (dirUri == null) {
                            result.error("bad_arguments", "dirUri required", null)
                        } else {
                            ioExecutor.execute {
                                val files = try {
                                    listBackups(dirUri)
                                } catch (error: Exception) {
                                    Log.w(TAG, "list snapshots failed", error)
                                    null
                                }
                                if (files == null) {
                                    replyOnMain(result) { it.error("list_failed", "unable to list backups", null) }
                                } else {
                                    replyOnMain(result) { it.success(files) }
                                }
                            }
                        }
                    }

                    "deleteBackupFiles" -> {
                        val dirUri = call.argument<String>("dirUri")
                        val names = call.argument<List<String>>("names").orEmpty()
                        if (dirUri == null) {
                            result.error("bad_arguments", "dirUri required", null)
                        } else {
                            ioExecutor.execute {
                                val ok = deleteBackups(dirUri, names)
                                replyOnMain(result) { it.success(ok) }
                            }
                        }
                    }

                    "storeWebDavCredentials" -> {
                        val payload = call.argument<String>("payload")
                        if (payload == null) {
                            result.error("bad_arguments", "payload required", null)
                        } else {
                            result.success(WebDavCredentialStore.store(this, payload))
                        }
                    }

                    "readWebDavCredentials" -> {
                        result.success(WebDavCredentialStore.read(this))
                    }

                    "clearWebDavCredentials" -> {
                        result.success(WebDavCredentialStore.clear(this))
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun applySecureFlag(enabled: Boolean) {
        if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    private fun pickBackupFolder(result: MethodChannel.Result) {
        if (pendingFolderResult != null) {
            result.error("busy", "folder picker already open", null)
            return
        }
        pendingFolderResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
            )
        }
        try {
            startActivityForResult(intent, REQUEST_PICK_FOLDER)
        } catch (error: Exception) {
            pendingFolderResult = null
            result.error("picker_failed", error.message, null)
        }
    }

    private fun pickImportFile(result: MethodChannel.Result) {
        if (pendingImportResult != null) {
            result.error("busy", "import picker already open", null)
            return
        }
        pendingImportResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf(
                    "application/json",
                    "text/plain",
                    "application/octet-stream",
                ),
            )
        }
        try {
            startActivityForResult(intent, REQUEST_PICK_IMPORT)
        } catch (error: Exception) {
            pendingImportResult = null
            result.error("picker_failed", error.message, null)
        }
    }

    /** 通过系统「新建文档」选择器导出当前加密容器。 */
    private fun saveBackupFile(
        name: String,
        bytes: ByteArray,
        result: MethodChannel.Result,
    ) {
        if (pendingSaveResult != null) {
            result.error("busy", "save picker already open", null)
            return
        }
        pendingSaveResult = result
        pendingSaveBytes = bytes
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/octet-stream"
            putExtra(Intent.EXTRA_TITLE, name)
        }
        try {
            startActivityForResult(intent, REQUEST_SAVE_BACKUP)
        } catch (error: Exception) {
            pendingSaveResult = null
            pendingSaveBytes = null
            result.error("save_failed", error.message, null)
        }
    }

    @Deprecated("Flutter embedding v2 still routes SAF results through onActivityResult")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        when (requestCode) {
            REQUEST_PICK_FOLDER -> handleFolderResult(resultCode, data)
            REQUEST_SAVE_BACKUP -> handleSaveResult(resultCode, data)
            REQUEST_PICK_IMPORT -> handleImportResult(resultCode, data)
            else -> super.onActivityResult(requestCode, resultCode, data)
        }
    }

    private fun handleFolderResult(resultCode: Int, data: Intent?) {
        val result = pendingFolderResult
        pendingFolderResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result?.success(null)
            return
        }
        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
            Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        try {
            contentResolver.takePersistableUriPermission(uri, flags)
        } catch (error: SecurityException) {
            Log.w(TAG, "persistable uri permission failed", error)
            result?.error("permission_denied", "persistable permission denied", null)
            return
        }
        val persisted = contentResolver.persistedUriPermissions.any {
            it.uri == uri && it.isReadPermission && it.isWritePermission
        }
        if (!persisted) {
            result?.error("permission_denied", "persistable permission not granted", null)
            return
        }
        val name = DocumentFile.fromTreeUri(this, uri)?.name ?: ""
        result?.success(mapOf("uri" to uri.toString(), "name" to name))
    }

    private fun handleSaveResult(resultCode: Int, data: Intent?) {
        val result = pendingSaveResult
        val bytes = pendingSaveBytes
        pendingSaveResult = null
        pendingSaveBytes = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || bytes == null) {
            result?.success(false)
            return
        }
        ioExecutor.execute {
            val written = try {
                contentResolver.openOutputStream(uri)?.use { output ->
                    output.write(bytes)
                    output.flush()
                    true
                } ?: false
            } catch (error: Exception) {
                Log.w(TAG, "save backup failed", error)
                false
            }
            replyOnMain(result) {
                if (written) {
                    it.success(true)
                } else {
                    it.error("save_failed", "unable to write selected document", null)
                }
            }
        }
    }

    private fun handleImportResult(resultCode: Int, data: Intent?) {
        val result = pendingImportResult
        pendingImportResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result?.success(null)
            return
        }
        ioExecutor.execute {
            try {
                val bytes = readImportBytes(uri)
                replyOnMain(result) { it.success(bytes) }
            } catch (error: ImportTooLargeException) {
                replyOnMain(result) {
                    it.error("too_large", "selected file exceeds import limit", null)
                }
            } catch (error: Exception) {
                Log.w(TAG, "read import failed", error)
                replyOnMain(result) {
                    it.error("read_failed", "unable to read selected document", null)
                }
            }
        }
    }

    private fun readImportBytes(uri: Uri): ByteArray {
        contentResolver.query(
            uri,
            arrayOf(OpenableColumns.SIZE),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst() && !cursor.isNull(0)) {
                val declared = cursor.getLong(0)
                if (declared > MAX_IMPORT_BYTES) throw ImportTooLargeException()
            }
        }
        val input = contentResolver.openInputStream(uri)
            ?: throw IOException("content provider returned no stream")
        input.use { stream ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            var total = 0L
            while (true) {
                val read = stream.read(buffer)
                if (read < 0) break
                total += read
                if (total > MAX_IMPORT_BYTES) throw ImportTooLargeException()
                output.write(buffer, 0, read)
            }
            return output.toByteArray()
        }
    }

    private fun releaseBackupFolder(dirUri: String) {
        try {
            contentResolver.releasePersistableUriPermission(
                Uri.parse(dirUri),
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        } catch (error: Exception) {
            Log.w(TAG, "release backup folder failed", error)
        }
    }

    private fun replyOnMain(
        result: MethodChannel.Result?,
        action: (MethodChannel.Result) -> Unit,
    ) {
        if (result == null) return
        runOnUiThread {
            try {
                if (isDestroyed) {
                    result.error("interrupted", "activity destroyed", null)
                } else {
                    action(result)
                }
            } catch (error: Exception) {
                Log.w(TAG, "reply to Dart failed", error)
            }
        }
    }

    private class ImportTooLargeException : Exception()

    /** 备份统一放在所选目录下的 KeyCase 子目录，避免污染用户目录根。 */
    private fun backupFolder(dirUri: String): DocumentFile? {
        val tree = DocumentFile.fromTreeUri(this, Uri.parse(dirUri)) ?: return null
        return tree.findFile(FOLDER_NAME) ?: tree.createDirectory(FOLDER_NAME)
    }

    private fun writeBackup(dirUri: String, name: String, bytes: ByteArray): Boolean {
        var temp: DocumentFile? = null
        return try {
            val folder = backupFolder(dirUri) ?: return false
            // 临时文件不匹配 keycase-*.kcbak，不会被轮转计入；完整写入后再改成正式名。
            val tempName = ".keycase-tmp-${UUID.randomUUID()}.part"
            val created = folder.createFile("application/octet-stream", tempName) ?: return false
            temp = created
            val output = contentResolver.openOutputStream(created.uri)
            if (output == null) {
                temp?.delete()
                return false
            }
            output.use {
                it.write(bytes)
                it.flush()
            }
            // 同名冲突（极端时钟回拨）宁可失败也不覆盖既有快照；Dart 侧会生成唯一名。
            if (folder.findFile(name) != null) {
                temp?.delete()
                return false
            }
            if (!created.renameTo(name)) {
                temp?.delete()
                return false
            }
            temp = null
            true
        } catch (error: Exception) {
            try {
                temp?.delete()
            } catch (_: Exception) {
                // 已经返回失败，清理失败只影响一个临时文件。
            }
            Log.w(TAG, "write snapshot failed", error)
            false
        }
    }

    private fun listBackups(dirUri: String): List<String> {
        val files = backupFolder(dirUri)
            ?.listFiles()
            ?.filter { it.isFile && it.name != null }
            ?: emptyList()
        return files
            .sortedWith(
                compareByDescending<DocumentFile> { it.lastModified() }
                    .thenByDescending { it.name ?: "" },
            )
            .mapNotNull { it.name }
    }

    private fun deleteBackups(dirUri: String, names: List<String>): Boolean {
        return try {
            val folder = backupFolder(dirUri) ?: return false
            var success = true
            for (name in names) {
                val file = folder.findFile(name)
                if (file != null && !file.delete()) success = false
            }
            success
        } catch (error: Exception) {
            Log.w(TAG, "delete snapshots failed", error)
            false
        }
    }

    override fun onDestroy() {
        // Activity 在系统选择器打开期间被回收时，Dart 侧 Future 不能永远悬挂。
        pendingFolderResult?.error("interrupted", "activity destroyed", null)
        pendingFolderResult = null
        pendingSaveResult?.error("interrupted", "activity destroyed", null)
        pendingSaveResult = null
        pendingSaveBytes = null
        pendingImportResult?.error("interrupted", "activity destroyed", null)
        pendingImportResult = null
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    companion object {
        private const val TAG = "KeyCaseNative"
        private const val CHANNEL = "top.talyra42.keycase/native"
        private const val REQUEST_PICK_FOLDER = 4711
        private const val REQUEST_SAVE_BACKUP = 4712
        private const val REQUEST_PICK_IMPORT = 4713
        private const val FOLDER_NAME = "KeyCase"
        private const val MAX_IMPORT_BYTES = 64L * 1024 * 1024 + 1024 * 1024 + 9
    }
}
