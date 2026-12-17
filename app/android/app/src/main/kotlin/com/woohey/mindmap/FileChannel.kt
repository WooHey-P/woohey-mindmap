package com.woohey.mindmap

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileNotFoundException
import java.util.concurrent.Executors

/** 오류 → DOMException 이름(Dart AccessError.name) */
class Fail(val name: String) : Exception(name)

/**
 * 원본 파일 채널(lib/file/mobile/mobile_access.dart): SAF 문서 URI를 그 자리에서 읽고 쓴다. id = content URI.
 * 고른 문서·폴더(트리)는 영구 URI 권한(읽기·쓰기)을 받아 재실행 뒤 최근 파일에서도 쓴다.
 * 파일 작업은 한 줄(io)에서, 결과는 메인 스레드로.
 */
class FileChannel(private val activity: Activity, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var picked: ((Uri?) -> Unit)? = null
    private val cr get() = activity.contentResolver
    private val channel = MethodChannel(messenger, "woohey_mindmap/file")
    private var ready = false // Dart가 takeIncoming으로 받을 준비를 알린 뒤에는 바로 보낸다
    private val pending = mutableListOf<Uri>() // 앱을 띄운 인텐트 등 Dart 준비 전에 온 파일

    init {
        channel.setMethodCallHandler(this)
    }

    /** 파일 관리자 등에서 이 앱으로 연 파일(VIEW 인텐트 — MainActivity). 영구 권한은 주는 제공자만(못 받으면 이번 실행 동안만) */
    fun incoming(intent: Intent?) {
        val u = intent?.takeIf { it.action == Intent.ACTION_VIEW }?.data ?: return
        if (u.scheme != "content") return
        if (!ready) {
            pending += u
            return
        }
        io.execute {
            val l = listOf(opened(u))
            main.post { if (l.isNotEmpty()) channel.invokeMethod("incoming", l) }
        }
    }

    /** 권한·이름 조회에 실패하면 {error, name} — Dart가 알린다 */
    private fun opened(u: Uri): Map<String, String> = try {
        take(u)
        info(u)
    } catch (e: Exception) {
        mapOf("error" to ((e as? Fail)?.name ?: if (e is SecurityException) "NotAllowedError" else "NotReadableError"), "name" to (u.lastPathSegment ?: ""))
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")
        when (call.method) {
            "takeIncoming" -> {
                ready = true
                val us = pending.toList()
                pending.clear()
                run(result) { us.map { opened(it) } }
            }
            "pickOpen" -> pick(openIntent(null), result) { u -> u?.let { take(it); info(it) } }
            "pickDir" -> pick(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(GRANT), result) { u -> u?.let { take(it); dirInfo(it) } }
            "existing" -> run(result) { child(tree(call), name(call))?.let { info(it) } }
            "create" -> run(result) { info(create(tree(call), name(call))) }
            "read" -> run(result) { read(Uri.parse(id)) }
            "write" -> run(result) { write(Uri.parse(id), call.argument<ByteArray>("bytes") ?: throw Fail("TypeError")); null }
            "permission" -> permission(Uri.parse(id), call.argument<Boolean>("write") == true, call.argument<Boolean>("request") == true, result)
            "sameEntry" -> result.success(same(call.argument("a"), call.argument("b")))
            else -> result.notImplemented()
        }
    }

    // ---------- 줄·피커 ----------
    private fun run(result: MethodChannel.Result, f: () -> Any?) {
        io.execute {
            try {
                val v = f()
                main.post { result.success(v) }
            } catch (e: Exception) {
                main.post { result.error(code(e), e.message, null) }
            }
        }
    }

    private fun code(e: Exception): String = when (e) {
        is Fail -> e.name
        is FileNotFoundException -> "NotFoundError"
        is SecurityException -> "NotAllowedError"
        else -> "NotReadableError"
    }

    /** 문서 피커(메인 스레드) → 고른 URI를 io 줄에서 처리. 취소면 null */
    private fun pick(intent: Intent, result: MethodChannel.Result, then: (Uri?) -> Any?) {
        if (picked != null) return result.error("InvalidStateError", null, null)
        picked = { u -> run(result) { then(u) } }
        try {
            activity.startActivityForResult(intent, REQ)
        } catch (e: ActivityNotFoundException) {
            // 형식 거르기를 못 하는 피커: 모든 파일(*/*)로 다시
            try {
                activity.startActivityForResult(Intent(intent).apply { removeExtra(Intent.EXTRA_MIME_TYPES) }, REQ)
            } catch (e2: ActivityNotFoundException) {
                picked = null
                result.error("NotSupportedError", e2.message, null)
            }
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQ) return false
        val done = picked
        picked = null
        done?.invoke(if (resultCode == Activity.RESULT_OK) data?.data else null)
        return true
    }

    /** .md는 제공자마다 text/markdown·text/plain·application/octet-stream, .whmind는 알려지지 않아 octet-stream·zip으로 보고한다 → 모두 보여 주고 앱이 바이트로 식별 */
    private fun openIntent(initial: Uri?) = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).addFlags(GRANT)
        .setType("*/*")
        .putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/vnd.woohey.whmind+zip", "application/zip", "text/markdown", "text/x-markdown", "text/plain", "application/octet-stream"))
        .apply { if (initial != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) putExtra(DocumentsContract.EXTRA_INITIAL_URI, initial) }

    // ---------- 권한 ----------
    /** 영구 권한(읽기·쓰기). 쓰기를 주지 않는 제공자면 읽기만 */
    private fun take(u: Uri) {
        try {
            cr.takePersistableUriPermission(u, RW)
        } catch (e: SecurityException) {
            try {
                cr.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } catch (_: SecurityException) {
            }
        }
    }

    /** 이 문서에 권한이 있는가. 폴더(트리) 안에서 만든 문서는 트리의 권한을 본다. 이번 실행의 임시 권한 + 영구 권한 목록 */
    private fun has(u: Uri, write: Boolean): Boolean {
        val target = if (DocumentsContract.isTreeUri(u)) DocumentsContract.buildTreeDocumentUri(u.authority, DocumentsContract.getTreeDocumentId(u)) else u
        val flag = if (write) Intent.FLAG_GRANT_WRITE_URI_PERMISSION else Intent.FLAG_GRANT_READ_URI_PERMISSION
        if (activity.checkUriPermission(target, Process.myPid(), Process.myUid(), flag) == PackageManager.PERMISSION_GRANTED) return true
        return cr.persistedUriPermissions.any { it.uri == target && (if (write) it.isWritePermission else it.isReadPermission) }
    }

    /** 권한이 있으면 granted(없는 문서는 읽기에서 NotFoundError — io와 같은 순서). 없으면(취소된 권한) prompt,
     *  request면 그 문서 위치에서 피커를 열어 같은 문서를 다시 고르게 한다. 원래 URI(트리 안 문서 등)는 여전히 권한이 없고
     *  다시 고른 단일 문서 URI에만 권한이 생겼으면 그 URI를 id로 돌려준다(Dart 핸들이 그 URI로 바뀐다) */
    private fun permission(u: Uri, write: Boolean, request: Boolean, result: MethodChannel.Result) {
        io.execute {
            val ok = try { has(u, write) } catch (_: Exception) { false }
            main.post {
                when {
                    ok -> result.success(mapOf("perm" to "granted"))
                    !request -> result.success(mapOf("perm" to "prompt"))
                    else -> pick(openIntent(u), result) { p ->
                        if (p == null || !same(p.toString(), u.toString())) mapOf("perm" to "denied")
                        else {
                            take(p)
                            when {
                                has(u, write) -> mapOf("perm" to "granted")
                                has(p, write) -> mapOf("perm" to "granted", "id" to p.toString())
                                else -> mapOf("perm" to "denied")
                            }
                        }
                    }
                }
            }
        }
    }

    /** 같은 문서: URI가 같거나, 같은 제공자의 같은 문서 id(트리 URI ↔ 단일 문서 URI) */
    private fun same(a: String?, b: String?): Boolean {
        if (a == null || b == null) return false
        if (a == b) return true
        val ua = Uri.parse(a)
        val ub = Uri.parse(b)
        val da = docId(ua) ?: return false
        return ua.authority == ub.authority && da == docId(ub)
    }

    private fun docId(u: Uri): String? = try { DocumentsContract.getDocumentId(u) } catch (_: Exception) { null }

    // ---------- 이름·폴더 ----------
    private fun displayName(u: Uri): String? =
        cr.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c -> if (c.moveToFirst()) c.getString(0) else null }

    private fun info(u: Uri) = mapOf("id" to u.toString(), "name" to (displayName(u) ?: u.lastPathSegment ?: ""))

    private fun treeDoc(tree: Uri) = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))

    private fun dirInfo(tree: Uri) = mapOf("id" to tree.toString(), "name" to (displayName(treeDoc(tree)) ?: ""))

    private fun tree(call: MethodCall) = Uri.parse(call.argument<String>("dir") ?: throw Fail("TypeError"))

    private fun name(call: MethodCall): String {
        val n = call.argument<String>("name") ?: ""
        if (n.isEmpty() || n.contains('/') || n == "." || n == "..") throw Fail("TypeMismatchError")
        return n
    }

    /** 폴더 바로 아래 같은 이름의 문서(만들지 않는다). 같은 이름의 폴더면 TypeMismatchError */
    private fun child(tree: Uri, name: String): Uri? {
        val kids = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        cr.query(kids, arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE), null, null, null)?.use { c ->
            while (c.moveToNext()) {
                if (c.getString(1) != name) continue
                if (c.getString(2) == Document.MIME_TYPE_DIR) throw Fail("TypeMismatchError")
                return DocumentsContract.buildDocumentUriUsingTree(tree, c.getString(0))
            }
        }
        return null
    }

    /** 있으면 그 문서(내용 그대로), 없으면 빈 문서를 만든다. octet-stream이라 제공자가 확장자를 덧붙이지 않는다.
     *  그 사이 같은 이름이 생겨 제공자가 「이름 (1)」로 만들었으면 지우고 기존 문서를 돌려준다(흐름이 「같은 이름」으로 묻는다) */
    private fun create(tree: Uri, name: String): Uri {
        child(tree, name)?.let { return it }
        val u = DocumentsContract.createDocument(cr, treeDoc(tree), "application/octet-stream", name) ?: throw Fail("NotAllowedError")
        if (displayName(u) == name) return u
        DocumentsContract.deleteDocument(cr, u)
        return child(tree, name) ?: throw Fail("InvalidModificationError")
    }

    // ---------- 읽기·쓰기 ----------
    private fun read(u: Uri): ByteArray = cr.openInputStream(u)?.use { it.readBytes() } ?: throw Fail("NotReadableError")

    /** "wt" = 쓰기 + 길이 0으로 자르기(그냥 "w"는 일부 제공자에서 뒤를 남긴다). 제자리 쓰기라 도중 실패하면 원본이 잘린다 —
     *  Dart(MobileAccess.writeBytes)가 쓰기 전 원래 바이트를 읽어 두고, 다시 읽어 확인한 뒤 실패면 되돌린다 */
    private fun write(u: Uri, bytes: ByteArray) {
        (cr.openOutputStream(u, "wt") ?: throw Fail("NotAllowedError")).use {
            it.write(bytes)
            it.flush()
        }
    }

    companion object {
        private const val REQ = 0x5744 // "WD"
        private const val RW = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        private const val GRANT = RW or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
    }
}
