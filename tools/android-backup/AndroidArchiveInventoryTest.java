import java.io.*;
import java.nio.*;
import java.nio.charset.*;
import java.security.*;
import java.util.*;
import javax.crypto.*;
import javax.crypto.spec.*;

public class AndroidArchiveInventoryTest {
    static final char[] PASSWORD="synthetic Test åś中".toCharArray();
    static byte[] corpus(int schema, boolean wrongChunkHash, boolean wrongTable, boolean extra) throws Exception {
        byte[] content=new byte[145000];
        new Random(1984).nextBytes(content);
        if(wrongChunkHash) content[0]^=1;
        MessageDigest sha=MessageDigest.getInstance("SHA-256");
        String hash=HexFormat.of().formatHex(sha.digest(content));
        if(wrongChunkHash) content[0]^=1;
        var p=new ByteArrayOutputStream(); var out=new DataOutputStream(p);
        out.writeInt(schema);
        var config=new ByteArrayOutputStream(); var d=new DataOutputStream(config);
        d.writeUTF("system");d.writeBoolean(true);d.writeUTF("FI");d.writeUTF("EUR");
        d.writeUTF("metric");d.writeUTF("");d.writeUTF("");d.writeUTF("fi");
        out.writeInt(config.size());out.write(config.toByteArray());
        int count=switch(schema) {case 11->24;case 12->25;case 13->26;case 14->32;case 15->34;default->35;};
        String[] defs=AndroidArchiveInventory.SCHEMA.strip().split("\\R");
        out.writeInt(count);
        for(int i=0;i<count;i++) {
            var pair=defs[i].split(":"); var cols=pair[1].split(",");
            out.writeUTF(wrongTable&&i==0?"attacker":pair[0]);out.writeInt(cols.length);
            for(String col:cols) out.writeUTF(col);
            if(pair[0].equals("documents")) {
                out.writeByte(1);
                string(out,"id-doc"); string(out,"Private title"); string(out,"image/png"); string(out,hash);
                integer(out,content.length); string(out,"photo");string(out,"private text");string(out,"");string(out,"");
            }
            if(pair[0].equals("document_chunks")) {
                for(int pos=0, off=0;off<content.length;pos++) {
                    int n=Math.min(131072,content.length-off);
                    out.writeByte(1);string(out,"id-doc");integer(out,pos);
                    out.writeByte(4);out.writeInt(n);out.write(content,off,n);off+=n;
                }
            }
            out.writeByte(0);
        }
        if(extra) out.writeByte(19);
        return p.toByteArray();
    }
    static void string(DataOutputStream d,String s)throws IOException {
        byte[] bytes=s.getBytes(StandardCharsets.UTF_8);d.writeByte(3);d.writeInt(bytes.length);d.write(bytes);
    }
    static void integer(DataOutputStream d,long x)throws IOException {d.writeByte(1);d.writeLong(x);}
    static byte[] encrypt(byte[] clear) throws Exception {
        // Independent description of the pinned Java/Android wire format; no production parser helpers.
        byte[] salt=new byte[16],prefix=new byte[8];
        new Random(42).nextBytes(salt);new Random(73).nextBytes(prefix);
        byte[] header=ByteBuffer.allocate(36).put("MYNESTB1".getBytes(StandardCharsets.US_ASCII))
                .putInt(600000).put(salt).put(prefix).array();
        var spec=new PBEKeySpec(PASSWORD,salt,600000,256);
        byte[] key=SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded();
        spec.clearPassword();
        var output=new ByteArrayOutputStream();var wire=new DataOutputStream(output);wire.write(header);
        for(int at=0,index=0;;index++) {
            int n=Math.min(65536,clear.length-at);
            var cipher=Cipher.getInstance("AES/GCM/NoPadding");
            var nonce=ByteBuffer.allocate(12).put(prefix).putInt(index).array();
            cipher.init(Cipher.ENCRYPT_MODE,new SecretKeySpec(key,"AES"),new GCMParameterSpec(128,nonce));
            cipher.updateAAD(header);cipher.updateAAD(ByteBuffer.allocate(8).putInt(index).putInt(n).array());
            wire.writeInt(n);wire.write(cipher.doFinal(clear,at,n));at+=n;
            if(n==0) break;
        }
        Arrays.fill(key,(byte)0);
        return output.toByteArray();
    }
    static void rejects(byte[] file,char[] password) throws Exception {
        try {
            AndroidArchiveInventory.inspect(new ByteArrayInputStream(file),password);
            throw new AssertionError("Unexpected acceptance");
        } catch(IOException expected) { }
    }
    static void run() throws Exception {
        for(int version=11;version<=16;version++) {
            var report=AndroidArchiveInventory.inspect(new ByteArrayInputStream(encrypt(corpus(version,false,false,false))),PASSWORD);
            if(report.schema()!=version||report.rowCounts().get("documents")!=1||
                report.rowCounts().get("document_chunks")!=2||report.attachmentBytes()!=145000)
                throw new AssertionError("Wrong aggregate counts");
        }
        byte[] valid=encrypt(corpus(16,false,false,false));
        rejects(valid,"wrong password".toCharArray());
        rejects(Arrays.copyOf(valid,valid.length-20),PASSWORD); // terminal frame removed
        rejects(Arrays.copyOf(valid,valid.length+1),PASSWORD);  // authenticated archive + outer trailing bytes
        byte[] altered=valid.clone();altered[73]^=1;rejects(altered,PASSWORD);
        rejects(encrypt(corpus(16,true,false,false)),PASSWORD);
        rejects(encrypt(corpus(16,false,true,false)),PASSWORD);
        rejects(encrypt(corpus(16,false,false,true)),PASSWORD);
        rejects(encrypt(corpus(17,false,false,false)),PASSWORD);
        System.out.println("PASS: schema 11–16; wrong password, missing terminal, outer/inner trailing bytes, modified ciphertext, document digest, table allowlist, unsupported schema");
    }
    public static void main(String[] args) throws Exception { run(); }
}
