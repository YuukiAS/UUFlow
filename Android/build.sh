#!/bin/sh
# 只建试用包，输出到独立的新目录。使用构建机自己的 Android 工具，绝不安装到设备。
set -eu
umask 077
cd "$(dirname "$0")"
: "${ANDROID_JAR:?Set ANDROID_JAR to the API 35 platform jar}"
: "${R8_JAR:?Set R8_JAR to the D8/R8 jar}"
: "${APKSIG_JAR:?Set APKSIG_JAR to the Android apksig jar}"
: "${OUTPUT:?Set OUTPUT to a new absolute directory}"
case "$OUTPUT" in /*) ;; *) exit 2 ;; esac
mkdir "$OUTPUT"
mkdir "$OUTPUT/tests" "$OUTPUT/res" "$OUTPUT/classes" "$OUTPUT/dex"
javac --release 8 -encoding UTF-8 -d "$OUTPUT/tests" src/Binding.java tests/BindingTest.java
java -cp "$OUTPUT/tests" app.uuflow.direct.BindingTest
aapt2 compile --dir res -o "$OUTPUT/res"
mkdir "$OUTPUT/drawable-nodpi"
cp ../Assets/AppIcon/AppIcon-1024.png "$OUTPUT/drawable-nodpi/uuflow.png"
aapt2 compile "$OUTPUT/drawable-nodpi/uuflow.png" -o "$OUTPUT/res"
aapt2 link -I "$ANDROID_JAR" --manifest AndroidManifest.xml --java "$OUTPUT/generated" \
    -o "$OUTPUT/unsigned.apk" "$OUTPUT"/res/*.flat
javac -source 8 -target 8 -encoding UTF-8 -bootclasspath "$ANDROID_JAR" \
    -d "$OUTPUT/classes" src/*.java "$OUTPUT/generated/app/uuflow/direct/R.java"
jar cf "$OUTPUT/classes.jar" -C "$OUTPUT/classes" .
java -cp "$R8_JAR" com.android.tools.r8.D8 --min-api 26 --lib "$ANDROID_JAR" \
    --output "$OUTPUT/dex" "$OUTPUT/classes.jar"
(cd "$OUTPUT/dex" && zip -q -X "$OUTPUT/unsigned.apk" classes.dex)
# 每个隔离包用自己的短期测试证书，不读取或复用任何既有签名。
UUFLOW_TRIAL_KEY=$(openssl rand -hex 24)
export UUFLOW_TRIAL_KEY
keytool -genkeypair -keystore "$OUTPUT/trial.p12" -storetype PKCS12 -alias trial \
    -storepass:env UUFLOW_TRIAL_KEY -keyalg EC -groupname secp256r1 -validity 90 \
    -dname 'CN=UUFlow Local Trial'
java -cp "$APKSIG_JAR" tests/SignTrial.java "$OUTPUT"
unset UUFLOW_TRIAL_KEY
aapt2 dump badging "$OUTPUT/UUFlowDirect.apk"
