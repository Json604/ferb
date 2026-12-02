# :core's consumer rules keep JNA and the phone library's bindings (found by name). zxing-cpp's reader is called from
# its native library by name too.
-keep class zxingcpp.** { *; }
# Terminal's page calls the app by these names (window.AndroidBridge, kb PHN-857)
-keepclassmembers class com.ferb.app.terminal.TerminalBridge {
    @android.webkit.JavascriptInterface <methods>;
}
