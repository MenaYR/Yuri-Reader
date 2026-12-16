# The embedded Node runtime bridge (yinode.c) resolves NodeRuntime by name
# through JNI (GetStaticMethodID onReady/onExit, and the exported
# Java_com_mena_yurireader_node_NodeRuntime_startNative symbol), so R8 must not
# rename or remove the class or any of its members.
-keep class com.mena.yurireader.node.NodeRuntime { *; }

# JNI looks native methods up by class and method name.
-keepclasseswithmembernames class * {
    native <methods>;
}
