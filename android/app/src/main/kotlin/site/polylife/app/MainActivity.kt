package site.polylife.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import site.polylife.app.science.ScienceChannel

class MainActivity : FlutterActivity() {
    private var science: ScienceChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        science = ScienceChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        science?.dispose()
        science = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
