package dev.slipstream.safecircle

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * Trip tracking runs in the main Dart isolate. By default FlutterActivity destroys its engine,
 * and with it that isolate, when the activity goes away, for example when the app is swiped out
 * of Recents. The engine is kept in a process-wide cache instead, so the isolate lives as long as
 * the process does. During a trip the location foreground service keeps the process alive.
 */
class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        cache.get(ENGINE_ID)?.let { return it }
        // Plugins are registered automatically when the engine is created.
        val engine = FlutterEngine(context.applicationContext)
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        cache.put(ENGINE_ID, engine)
        return engine
    }

    override fun shouldDestroyEngineWithHost(): Boolean = false

    private companion object {
        const val ENGINE_ID = "safecircle_main"
    }
}
