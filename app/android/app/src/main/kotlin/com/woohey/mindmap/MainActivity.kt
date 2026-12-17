package com.woohey.mindmap

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var files: FileChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        files = FileChannel(this, flutterEngine.dartExecutor.binaryMessenger).also { it.incoming(intent) }
    }

    /** 실행 중에 파일 관리자에서 또 연 파일(launchMode singleTop) */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        files?.incoming(intent)
    }

    @Deprecated("FlutterActivity는 아직 Activity Result API가 아니라 onActivityResult로 받는다")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (files?.onActivityResult(requestCode, resultCode, data) != true) super.onActivityResult(requestCode, resultCode, data)
    }
}
