import com.android.apksig.ApkSigner;
import com.android.apksig.ApkVerifier;
import java.io.File;
import java.io.RandomAccessFile;
import java.util.zip.ZipFile;
import java.util.zip.ZipEntry;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.cert.X509Certificate;
import java.util.Collections;

class SignTrial {
    // 该试用包无本机库。较新的 Android 要求资源表不压缩且四字节对齐。
    private static void checkTable(File apk) throws Exception {
        try (ZipFile zip = new ZipFile(apk); RandomAccessFile input = new RandomAccessFile(apk, "r")) {
            ZipEntry table = zip.getEntry("resources.arsc");
            if (table == null || table.getMethod() != ZipEntry.STORED) throw new IllegalStateException("resources.arsc");
            while (Integer.reverseBytes(input.readInt()) == 0x04034b50) {
                input.skipBytes(2);
                int flags = Short.toUnsignedInt(Short.reverseBytes(input.readShort()));
                input.skipBytes(10);
                long size = Integer.toUnsignedLong(Integer.reverseBytes(input.readInt()));
                input.skipBytes(4);
                byte[] name = new byte[Short.toUnsignedInt(Short.reverseBytes(input.readShort()))];
                int extra = Short.toUnsignedInt(Short.reverseBytes(input.readShort()));
                input.readFully(name);
                input.skipBytes(extra);
                if (new String(name, java.nio.charset.StandardCharsets.UTF_8).equals(table.getName())) {
                    if (input.getFilePointer() % 4 != 0) throw new IllegalStateException("unaligned table");
                    return;
                }
                if ((flags & 8) != 0) throw new IllegalStateException("unexpected descriptor");
                input.seek(input.getFilePointer() + size);
            }
            throw new IllegalStateException("missing table");
        }
    }

    public static void main(String[] args) throws Exception {
        File dir = new File(args[0]);
        char[] password = System.getenv("UUFLOW_TRIAL_KEY").toCharArray();
        KeyStore store = KeyStore.getInstance(new File(dir, "trial.p12"), password);
        PrivateKey key = (PrivateKey) store.getKey("trial", password);
        X509Certificate cert = (X509Certificate) store.getCertificate("trial");
        ApkSigner.SignerConfig config = new ApkSigner.SignerConfig.Builder(
            "trial", key, Collections.singletonList(cert)).build();
        File apk = new File(dir, "UUFlowDirect.apk");
        new ApkSigner.Builder(Collections.singletonList(config)).setInputApk(new File(dir, "unsigned.apk"))
            .setOutputApk(apk).setAlignmentPreserved(false).setV1SigningEnabled(false).setV2SigningEnabled(true)
            .setV3SigningEnabled(true).setV4SigningEnabled(false).build().sign();
        ApkVerifier.Result result = new ApkVerifier.Builder(apk).build().verify();
        if (!result.isVerified() || !result.isVerifiedUsingV2Scheme() || !result.isVerifiedUsingV3Scheme()
                || !result.getSignerCertificates().equals(Collections.singletonList(cert))) {
            throw new IllegalStateException("Signing verification failed " + result.getErrors());
        }
        checkTable(apk);
        System.out.println("APK signature v2 and v3 verified, resources.arsc aligned");
    }
}
