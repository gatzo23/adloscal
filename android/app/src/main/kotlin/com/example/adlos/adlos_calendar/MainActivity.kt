package com.example.adlos.adlos_calendar

import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.adlos/interlocking"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getSiblingProfile") {
                try {
                    val candidateUris = listOf(
                        Uri.parse("content://com.kaitech.adlos.provider/data"),
                        Uri.parse("content://com.kaitech.adlos.provider/profile"),
                        Uri.parse("content://com.example.adlos.provider/data"),
                        Uri.parse("content://com.example.adlos.provider/profile")
                    )
                    var cursor: android.database.Cursor? = null
                    for (candidateUri in candidateUris) {
                        try {
                            cursor = contentResolver.query(candidateUri, null, null, null, null)
                            if (cursor != null && cursor.moveToFirst()) {
                                break
                            }
                            cursor?.close()
                            cursor = null
                        } catch (_: Exception) {
                            cursor?.close()
                            cursor = null
                        }
                    }

                    if (cursor != null && cursor.moveToFirst()) {
                        val nameIdx = cursor.getColumnIndex("username")
                        val idIdx = cursor.getColumnIndex("my_contact_id")
                        val serverIdx = cursor.getColumnIndex("server_url")
                        val contactsIdx = cursor.getColumnIndex("contacts_json")
                        val tasksIdx = cursor.getColumnIndex("scheduled_tasks_json")

                        val username = if (nameIdx >= 0) cursor.getString(nameIdx) else ""
                        val contactId = if (idIdx >= 0) cursor.getString(idIdx) else ""
                        val serverUrl = if (serverIdx >= 0) cursor.getString(serverIdx) else ""
                        val contactsJson = if (contactsIdx >= 0) cursor.getString(contactsIdx) else "[]"
                        val tasksJson = if (tasksIdx >= 0) cursor.getString(tasksIdx) else "[]"
                        cursor.close()
                        result.success(mapOf(
                            "username" to username,
                            "my_contact_id" to contactId,
                            "server_url" to serverUrl,
                            "contacts_json" to contactsJson,
                            "scheduled_tasks_json" to tasksJson
                        ))
                    } else {
                        cursor?.close()
                        result.success(null)
                    }
                } catch (e: Exception) {
                    result.success(null)
                }
            } else {
                result.notImplemented()
            }
        }
    }
}
