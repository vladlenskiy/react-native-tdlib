# Consumer R8/ProGuard rules for react-native-tdlib. Apps that minify their
# release build pick these up through consumerProguardFiles.

# The tdjni native code finds TdApi classes, fields, constructors and Client
# callbacks by name, and TdLibJson maps "@type" names and snake_case keys to
# TdApi classes and fields by reflection. Renaming or removing any of them
# breaks TDLib at run time.
-keep class org.drinkless.tdlib.** { *; }

# The module builds the tdlib-update event type from TdApi class names and is
# registered with React Native by class name.
-keep class com.reactnativetdlib.tdlibclient.** { *; }
