package com.example.abbott_helper

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val preferencesChannel = "abbott_helper/preferences"
    private val storageChannel = "abbott_helper/storage"
    private val preferencesName = "abbott_helper_preferences"
    private val pickFolderRequestCode = 4091
    private var pendingFolderResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, preferencesChannel).setMethodCallHandler { call, result ->
            val preferences = getSharedPreferences(preferencesName, Context.MODE_PRIVATE)
            val key = call.argument<String>("key")

            if (key.isNullOrBlank()) {
                result.error("invalid_key", "Preference key is required", null)
                return@setMethodCallHandler
            }

            when (call.method) {
                "getString" -> result.success(preferences.getString(key, null))
                "setString" -> {
                    val value = call.argument<String>("value") ?: ""
                    preferences.edit().putString(key, value).apply()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, storageChannel).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickFolder" -> {
                    if (pendingFolderResult != null) {
                        result.error("busy", "Folder picker is already open", null)
                        return@setMethodCallHandler
                    }
                    pendingFolderResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
                        )
                    }
                    startActivityForResult(intent, pickFolderRequestCode)
                }
                "getDefaultAndroidDir" -> {
                    val dir = getExternalFilesDir(Environment.DIRECTORY_PICTURES) ?: filesDir
                    result.success("${dir.absolutePath}/AbbottEventScreenshots")
                }
                "saveBytesToTree" -> {
                    try {
                        val treeUriStr = call.argument<String>("treeUri")
                        val fileName = call.argument<String>("fileName")
                        val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                        val bytes = call.argument<ByteArray>("bytes")
                        if (treeUriStr.isNullOrBlank() || fileName.isNullOrBlank() || bytes == null) {
                            result.error("invalid_args", "Missing arguments", null)
                            return@setMethodCallHandler
                        }
                        val treeUri = Uri.parse(treeUriStr)
                        val docId = DocumentsContract.getTreeDocumentId(treeUri)
                        val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                        val createdUri = DocumentsContract.createDocument(
                            contentResolver,
                            parentDocUri,
                            mimeType,
                            fileName
                        )
                        if (createdUri == null) {
                            result.error("create_failed", "Could not create document", null)
                            return@setMethodCallHandler
                        }
                        contentResolver.openOutputStream(createdUri)?.use { out ->
                            out.write(bytes)
                            out.flush()
                        }
                        result.success(createdUri.toString())
                    } catch (e: Exception) {
                        result.error("save_failed", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == pickFolderRequestCode) {
            val res = pendingFolderResult
            pendingFolderResult = null
            if (res == null) return
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val uri = data.data!!
                try {
                    val takeFlags = data.flags and
                        (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    contentResolver.takePersistableUriPermission(
                        uri,
                        if (takeFlags != 0) takeFlags else (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    )
                } catch (_: Exception) {
                }
                res.success(uri.toString())
            } else {
                res.success(null)
            }
        }
    }
}
