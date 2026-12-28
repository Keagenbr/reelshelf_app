# Release builds shrink unused code. libtorrent4j's native library finds its Java classes by name,
# so they must be kept.
-keep class org.libtorrent4j.** { *; }
-keep class org.libtorrent4j.swig.** { *; }
-keepclassmembers class org.libtorrent4j.swig.libtorrent_jni { *; }
