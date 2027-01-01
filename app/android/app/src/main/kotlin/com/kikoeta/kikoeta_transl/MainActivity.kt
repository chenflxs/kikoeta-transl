package com.kikoeta.kikoeta_transl

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        KtEngineHost.getOrCreateEngine(applicationContext)

    override fun shouldDestroyEngineWithHost(): Boolean = false
}
