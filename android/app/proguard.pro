-keepattributes SourceFile,LineNumberTable
# Called from C and looked up by name.
-keepclasseswithmembernames class * { native <methods>; }
# Amazon's shop, in its app only.
-dontwarn com.amazon.**
-keep class com.amazon.** { *; }
-keepattributes *Annotation*
