# Gradle 9 patches for the `.tooling/flutter-ohos-322` fork

The Flutter fork lives at `.tooling/flutter-ohos-322/` and is **not under
git**. These patches make its `flutter_tools` Gradle plugin compile and run
under Gradle 9.5 + AGP 9.3.1. Apply them after copying the fork to a new
machine (see the 0.4.0 handoff checklist).

File: `packages/flutter_tools/gradle/src/main/groovy/flutter.groovy`

## 1. Remove the `groovy.xml.QName` import

Gradle 9 does not expose `groovy-xml` to `compileGroovy`, so
`import groovy.xml.QName` fails with "unable to resolve class".

## 2. Rewrite `addTasksForOutputsAppLinkSettings` manifest parsing to JDK DOM

`XmlParser` (groovy-xml) is unavailable at runtime under Gradle 9 as well.
Replace the manifest traversal with `javax.xml.parsers.DocumentBuilderFactory`
(`setNamespaceAware(true)`), reading `android:name` via
`getAttributeNS("http://schemas.android.com/apk/res/android", "name")`. Data
attributes come from the named item list, mapping
`scheme`/`host`/`path`/`pathPattern`/`pathAdvancedPattern`/`pathPrefix`/`pathSuffix`.
The Deeplink expansion, `IntentFilterCheck` results and JSON output stay
byte-identical.

## 3. Use `proguard-android-optimize.txt`

AGP 9 removed `proguard-android.txt`.

## 4. `Project.exec` removal (Gradle 9)

- `BaseFlutterTask.buildBundle`: add
  `@Inject abstract ExecOperations getExecOperations()` (imports
  `org.gradle.process.ExecOperations`, `javax.inject.Inject`), replace
  `project.exec {` with `execOperations.exec {`, and drop the
  `logging.captureStandardError` line (not on `ExecOperations.exec`).
  `FlutterTask` must become `abstract` for the injected getter.
- `generateLockfiles` task: replace `rootProject.exec {` with a plain
  `ProcessBuilder` invocation of `gradlew` (keeps `FlutterPlugin`
  non-abstract; making it abstract breaks Groovy decoration).

## 5. De-privatize FlutterPlugin members

Gradle decorates the plugin class (`FlutterPlugin_Decorated`); Groovy
dynamic dispatch from DSL closures cannot reach private members of the
decorated object. De-privatize:

- all methods referenced through `this.&` method pointers
  (`configurePluginProject`, `configurePluginDependencies`),
- methods called inside closures with a DSL delegate
  (`shouldSplitPerAbi`, `useLocalEngine`, `isVerbose`, `isFastStart`,
  `shouldShrinkResources`, and friends — de-privatizing every private
  method is the safe blanket fix),
- instance fields (`project`, `flutterRoot`, `flutterExecutable`,
  `kWebsiteDeploymentAndroidBuildConfig`, ...),
- static constants (`PLATFORM_ARCH_MAP`, `ABI_VERSION`, ...).

## 6. App-side (committed in git)

- `app/android/app/build.gradle.kts`: `flutter.versionCode()` /
  `flutter.versionName()` (method call, not property), `compileSdk = 36`
  (mobile_scanner AAR metadata), resolutionStrategy forcing
  `espresso-core`/`espresso-idling-resource` to 3.7.0 (the 3.2.0 pair
  shares the `androidx.test.espresso` namespace, which AGP 9 rejects).
- `app/android/build.gradle.kts` + `settings.gradle.kts`: Aliyun maven
  mirrors first (direct dl.google.com TLS is unreliable here).
- Builds need a JDK with `jlink`: the DevEco JBR (JDK 25) has none. Use
  `JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home`.
- A stale Gradle daemon can cache a dead HTTP proxy
  (`127.0.0.1:7897`) from the environment that started it — kill the
  daemons (`gradle --stop` / `pkill -f GradleDaemon`) if downloads fail
  with "Connect to 127.0.0.1 failed".
