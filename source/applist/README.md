# App list helper (dex)

自研的纯反射 Java 辅助程序：通过 Android 的 AssetManager/Resources 读取各 APK 的
AndroidManifest.xml 与资源表，输出 base64(pkg)、base64(label)、base64(icon PNG) 以及
系统应用标记，供 WebUI 全屏应用选择器使用。

构建（JDK 8+ 与 r8/d8 jar）：

```sh
javac -source 8 -target 8 AppListHelper2.java
java -cp r8.jar com.android.tools.r8.D8 --release --min-api 31 --output . AppListHelper2\$1.class AppListHelper2.class
# 产物 classes.dex 复制为 module/bin/applist.dex
```
