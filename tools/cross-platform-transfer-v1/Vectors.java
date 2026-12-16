import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.*;
import java.text.Normalizer;
import java.util.*;
import javax.crypto.*;
import javax.crypto.spec.*;

/** Synthetic fixtures only, not a production or app-specific decoder. */
class Vectors {
    static final int BLOCK = 65536, CAP = 200000;
    static final String PASS = "fixture-Re\u0301sume\u0301-\u03a9";
    static final byte[] PREFIX = ByteBuffer.allocate(16)
        .put("VLADIXFR".getBytes(StandardCharsets.US_ASCII))
        .put(new byte[]{1,1,1,0}).putInt(600000).array();

    static byte[] concat(byte[]... parts) throws Exception {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        for (byte[] p : parts) b.write(p);
        return b.toByteArray();
    }
    static byte[] sha(byte[] b) throws Exception { return MessageDigest.getInstance("SHA-256").digest(b); }
    static byte[] longBytes(long n) { return ByteBuffer.allocate(8).putLong(n).array(); }
    static byte[] bytes(ByteBuffer b, int n) {
        if (n < 0 || n > b.remaining()) throw new IllegalArgumentException("length");
        byte[] o = new byte[n]; b.get(o); return o;
    }
    // RFC 8018 one-output-block PBKDF2, with explicit UTF-8 rather than provider-dependent char conversion.
    static byte[] key(String pass, byte[] salt) throws Exception {
        byte[] password = Normalizer.normalize(pass, Normalizer.Form.NFC).getBytes(StandardCharsets.UTF_8);
        Mac prf = Mac.getInstance("HmacSHA256");
        prf.init(new SecretKeySpec(password, "HmacSHA256"));
        byte[] u = prf.doFinal(concat(salt, new byte[]{0,0,0,1}));
        byte[] derived = u.clone();
        for (int i=1; i<600000; i++) {
            u = prf.doFinal(u);
            for (int j=0; j<32; j++) derived[j] ^= u[j];
        }
        return derived;
    }
    static byte[] block(int mode, byte[] key, byte[] hdr, long counter, byte[] frameHeader, byte[] input) throws Exception {
        byte[] ix = longBytes(counter);
        Cipher aes = Cipher.getInstance("AES/GCM/NoPadding");
        aes.init(mode, new SecretKeySpec(key, "AES"),
            new GCMParameterSpec(128, concat("XFR1".getBytes(StandardCharsets.US_ASCII), ix)));
        aes.updateAAD(concat(hdr, ix, frameHeader));
        return aes.doFinal(input);
    }
    static byte[] finalBody(byte[] b) throws Exception { return concat(longBytes(b.length), sha(b)); }
    static byte[] encryptFrame(byte[] k, byte[] hdr, long index, int type, byte[] p) throws Exception {
        byte[] fh = ByteBuffer.allocate(5).put((byte)type).putInt(p.length).array();
        return concat(fh, block(Cipher.ENCRYPT_MODE, k, hdr, index, fh, p));
    }
    static byte[] encode(byte[] body) throws Exception {
        byte[] salt = new byte[16];
        for (int i=0; i<16; i++) salt[i] = (byte)(16 + i);
        byte[] hdr = concat(PREFIX, salt);
        byte[] k = key(PASS, salt);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        out.write(hdr);
        long i = 0;
        for (int p=0; p<body.length; p+=BLOCK)
            out.write(encryptFrame(k, hdr, i++, 0, Arrays.copyOfRange(body, p, Math.min(body.length, p+BLOCK))));
        out.write(encryptFrame(k, hdr, i, 1, finalBody(body)));
        return out.toByteArray();
    }
    static byte[] decode(byte[] wire, String pass) throws Exception {
        if (wire.length < 32 || wire.length > CAP + 150 || !Arrays.equals(PREFIX, Arrays.copyOf(wire, 16)))
            throw new IllegalArgumentException("header");
        ByteBuffer data = ByteBuffer.wrap(wire);
        byte[] hdr = bytes(data, 32);
        byte[] k = key(pass, Arrays.copyOfRange(hdr, 16, 32));
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        boolean shortFrame = false;
        long i = 0;
        while (data.remaining() >= 5) {
            byte[] fh = bytes(data, 5);
            ByteBuffer meta = ByteBuffer.wrap(fh);
            int kind = meta.get() & 255, length = meta.getInt();
            if (!(kind==0 && !shortFrame && 1<=length && length<=BLOCK || kind==1 && length==40))
                throw new IllegalArgumentException("frame");
            byte[] actual = block(Cipher.DECRYPT_MODE, k, hdr, i++, fh, bytes(data, length+16));
            if (kind==1) {
                byte[] body = out.toByteArray();
                if (body.length==0 || data.hasRemaining() || !MessageDigest.isEqual(actual, finalBody(body)))
                    throw new IllegalArgumentException("terminator/EOF");
                return body;
            }
            if (length > CAP - out.size()) throw new IllegalArgumentException("cap");
            out.write(actual);
            shortFrame = length != BLOCK;
        }
        throw new IllegalArgumentException("no terminal");
    }
    static void reject(byte[] bad, String password) throws Exception {
        try { decode(bad, password); }
        catch (IllegalArgumentException | GeneralSecurityException rejected) { return; }
        throw new AssertionError("accepted invalid fixture");
    }
    public static void main(String[] args) throws Exception {
        Path directory = Path.of(args[0]);
        byte[] py = Files.readAllBytes(directory.resolve("python.vladi-transfer"));
        byte[] pyBody = Files.readAllBytes(directory.resolve("python.body"));
        if (!Arrays.equals(decode(py, Normalizer.normalize(PASS, Normalizer.Form.NFC)), pyBody))
            throw new AssertionError("Python -> Java");
        byte[] body = Files.readAllBytes(directory.resolve("java.body"));
        byte[] wire = encode(body);
        Files.write(directory.resolve("java.vladi-transfer"), wire, StandardOpenOption.CREATE_NEW);
        reject(py, PASS + "wrong");
        try (DirectoryStream<Path> negatives = Files.newDirectoryStream(directory, "bad-*")) {
            for (Path invalid : negatives) reject(Files.readAllBytes(invalid), PASS);
        }
        System.out.println("Java: independent AES-GCM/PBKDF2 interoperable fixtures and invalid-frame checks passed.");
    }
}
