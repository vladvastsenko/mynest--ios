import java.io.*;
import java.nio.*;
import java.nio.charset.*;
import java.nio.file.*;
import java.security.*;
import java.util.*;
import javax.crypto.*;
import javax.crypto.spec.*;

/** MyNest Android backup inventory; no import, extraction, network or plaintext output. */
public class AndroidArchiveInventory {
    static final int FRAME=65536, MAX_FRAMES=131072, ROUNDS=600000, CELL=4*1024*1024;
    static final int MAX_ROWS=2_000_000, MAX_DOCS=25_000, DOCUMENT=100*1024*1024, CHUNK=128*1024;
    static final byte[] MAGIC="MYNESTB1".getBytes(StandardCharsets.US_ASCII);
    // Verified against Android 72414bac exported Room 15 definitions and additive migration 15→16.
    static final String SCHEMA="""
households:id,displayName
assets:id,title,category,manufacturer,model,serial,purchased,shop,priceMinor,currency,location,notes
documents:id,title,mime,sha256,byteCount,category,recognizedText,expiresOn,tags
warranties:id,assetId,months,endsOn,reminderDays,notes
document_chunks:documentId,position,bytes
asset_documents:assetId,documentId
calendar_events:id,title,date,time,module,recordId,repeat,reminders,notes
receipts:documentId,merchant,date,currency,totalMinor
receipt_lines:documentId,position,name,quantity,unitMinor,amountMinor
vehicles:id,title,type,make,model,year,vin,registration,notes
vehicle_logs:id,vehicleId,kind,date,km,title,notes,quantity,full,costMinor,currency,documentId
vehicle_plans:id,vehicleId,kind,title,dueDate,dueKm,repeatMonths,repeatKm,reminderDays,notes
vehicle_documents:vehicleId,documentId
stock_products:id,title,category,location,unit,minimum,barcode
stock_batches:id,productId,received,expires,quantity,reminderDays
stock_movements:id,productId,batchId,date,delta
shopping_items:id,title,quantity,unit,productId,done,listName
stock_receipt_imports:lineKey,documentId,position,batchId,documentHash
care_plans:id,title,category,location,assetId,dueDate,repeatDays,repeatMonths,reminderDays,notes,active
care_materials:planId,productId,quantity
care_logs:id,planId,title,assetId,date,notes,costMinor,currency,documentId,materialsUsed
manual_expenses:id,title,date,currency,minor,category,notes,documentId,module,recordId
expense_labels:sourceKey,category,receiptId,excluded
expense_budgets:month,currency,category,limitMinor
incomes:id,title,date,currency,minor,category,notes
confirmed_purchases:id,title,date,quantity,unit
shopping_preferences:id,title,category,favorite,quantity,unit
home_meters:id,title,unit,notes
meter_readings:id,meterId,date,value
home_payments:id,module,title,due,currency,minor,months,anchor,reminderDays,active,notes
pets:id,title,species,birthday,notes
pet_records:id,petId,kind,title,date,nextDate,repeat,reminderDays,notes
medicines:id,title,quantity,expires,reminderDays,person,dose,startDate,endDate,times,notes,active
medicine_photos:medicineId,documentId
asset_categories:name
""";

    record Result(int schema, Map<String,Integer> rowCounts, long attachmentBytes) {}
    static IOException invalid() { return new IOException("Invalid or unsupported archive"); }
    static void need(boolean valid) throws IOException { if(!valid) throw invalid(); }
    static byte[] read(DataInputStream d,int n) throws IOException {
        byte[] v=d.readNBytes(n); need(v.length==n); return v;
    }
    static void skipCell(DataInputStream d) throws IOException {
        switch(d.readUnsignedByte()) {
            case 0 -> { }
            case 1 -> d.readLong();
            case 2 -> need(Double.isFinite(d.readDouble()));
            case 3, 4 -> {
                int n=d.readInt(); need(n>=0 && n<=CELL);
                d.skipNBytes(n);
            }
            default -> throw invalid();
        }
    }
    static String string(DataInputStream d,int max) throws IOException {
        need(d.readUnsignedByte()==3);
        int n=d.readInt(); need(n>=0&&n<=max);
        byte[] bytes=read(d,n);
        try { return StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString(); }
        finally { Arrays.fill(bytes,(byte)0); }
    }
    static long integer(DataInputStream d) throws IOException { need(d.readUnsignedByte()==1); return d.readLong(); }
    static class Document {
        final String hash; final long size; final MessageDigest digest;
        long bytes; long position;
        Document(String hash,long size) throws GeneralSecurityException {
            this.hash=hash; this.size=size; digest=MessageDigest.getInstance("SHA-256");
        }
    }
    static byte[] key(char[] password,byte[] header) throws GeneralSecurityException {
        PBEKeySpec spec=new PBEKeySpec(password,Arrays.copyOfRange(header,12,28),ROUNDS,256);
        try { return SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded(); }
        finally { spec.clearPassword(); }
    }
    static byte[] transform(int mode,byte[] key,byte[] header,int index,int n,byte[] input) throws GeneralSecurityException {
        Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
        byte[] nonce=ByteBuffer.allocate(12).put(header,28,8).putInt(index).array();
        cipher.init(mode,new SecretKeySpec(key,"AES"),new GCMParameterSpec(128,nonce));
        cipher.updateAAD(header);
        cipher.updateAAD(ByteBuffer.allocate(8).putInt(index).putInt(n).array());
        return cipher.doFinal(input);
    }
    static final class Frames extends InputStream {
        final DataInputStream source;
        final byte[] header,key;
        byte[] current=new byte[0];
        int index,cursor;
        boolean end;
        Frames(InputStream raw,char[] password) throws IOException,GeneralSecurityException {
            source=new DataInputStream(raw);
            header=AndroidArchiveInventory.read(source,36);
            need(Arrays.equals(MAGIC,Arrays.copyOf(header,8))&&ByteBuffer.wrap(header,8,4).getInt()==ROUNDS);
            need(password.length>=4&&password.length<=256);
            key=key(password,header);
        }
        private boolean more() throws IOException {
            if(cursor<current.length) return true;
            if(end) return false;
            need(index<MAX_FRAMES);
            int size=source.readInt(); need(size>=0&&size<=FRAME);
            byte[] encrypted=AndroidArchiveInventory.read(source,size+16);
            try {
                Arrays.fill(current,(byte)0);
                current=transform(Cipher.DECRYPT_MODE,key,header,index++,size,encrypted);
            } catch(GeneralSecurityException e) { throw invalid(); }
            cursor=0;
            if(size==0) { need(source.read()==-1); end=true; }
            return !end;
        }
        public int read() throws IOException { return more()?current[cursor++]&255:-1; }
        public int read(byte[] out,int off,int n) throws IOException {
            Objects.checkFromIndexSize(off,n,out.length);
            if(n==0) return 0;
            if(!more()) return -1;
            n=Math.min(n,current.length-cursor);
            System.arraycopy(current,cursor,out,off,n); cursor+=n; return n;
        }
        public void close() { Arrays.fill(current,(byte)0); Arrays.fill(key,(byte)0); }
    }
    static Result inspect(InputStream raw,char[] pwd) throws IOException,GeneralSecurityException {
        try(Frames frames=new Frames(raw,pwd)) {
            var d=new DataInputStream(frames);
            int schema=d.readInt();
            int tables=switch(schema) {case 11->24; case 12->25; case 13->26; case 14->32; case 15->34; case 16->35; default->throw invalid();};
            int settingsSize=d.readInt(); need(settingsSize>=0 && settingsSize<=8192);
            byte[] settings=read(d,settingsSize);
            try(var local=new DataInputStream(new ByteArrayInputStream(settings))) {
                local.readUTF(); need(local.readUnsignedByte()<=1);
                for(int i=0;i<6;i++) local.readUTF();
                need(local.read()==-1);
            } finally { Arrays.fill(settings,(byte)0); }
            need(d.readInt()==tables);
            Map<String,Integer> counts=new LinkedHashMap<>();
            Map<String,Document> documents=new HashMap<>();
            long attachmentBytes=0; int rows=0;
            String[] schemaLines=SCHEMA.strip().split("\\R");
            for(int i=0;i<tables;i++) {
                String[] pair=schemaLines[i].split(":");
                String table=pair[0]; String[] columns=pair[1].split(",");
                need(d.readUTF().equals(table)&&d.readInt()==columns.length);
                for(String column:columns) need(d.readUTF().equals(column));
                int total=0;
                for(int marker; (marker=d.readUnsignedByte())!=0; total++) {
                    need(marker==1&&++rows<=MAX_ROWS);
                    if(table.equals("documents")) {
                        String id=string(d,1024);
                        skipCell(d); skipCell(d);
                        String hash=string(d,64); long bytes=integer(d);
                        need(hash.matches("[0-9a-f]{64}")&&bytes>0&&bytes<=DOCUMENT&&documents.size()<MAX_DOCS);
                        need(documents.putIfAbsent(id,new Document(hash,bytes))==null);
                        attachmentBytes+=bytes;
                        for(int col=5;col<columns.length;col++) skipCell(d);
                    } else if(table.equals("document_chunks")) {
                        Document doc=documents.get(string(d,1024));
                        long position=integer(d); need(doc!=null&&position==doc.position++);
                        need(d.readUnsignedByte()==4);
                        int size=d.readInt(); need(size>0&&size<=CHUNK&&doc.bytes+size<=doc.size);
                        byte[] bytes=read(d,size);
                        try { doc.bytes+=size; need(doc.bytes==doc.size||size==CHUNK); doc.digest.update(bytes); }
                        finally { Arrays.fill(bytes,(byte)0); }
                    } else {
                        for(int col=0;col<columns.length;col++) skipCell(d);
                    }
                }
                counts.put(table,total);
            }
            need(d.read()==-1&&frames.end);
            for(Document doc:documents.values())
                need(doc.bytes==doc.size&&HexFormat.of().formatHex(doc.digest.digest()).equals(doc.hash));
            return new Result(schema,Collections.unmodifiableMap(counts),attachmentBytes);
        }
    }
    public static void main(String[] args) {
        if(args.length!=1||System.console()==null) {
            System.err.println("Usage: java AndroidArchiveInventory.java <encrypted Android archive> (interactive terminal required)");
            System.exit(2); return;
        }
        char[] password=System.console().readPassword("Archive password: ");
        if(password==null) { System.exit(2); return; }
        try(var raw=new BufferedInputStream(Files.newInputStream(Path.of(args[0])))) {
            Result report=inspect(raw,password);
            System.out.printf("Authenticated Android archive, schema %d%n",report.schema());
            report.rowCounts().forEach((table,count)->System.out.printf("%s: %d%n",table,count));
            System.out.printf("Total verified attachment bytes: %d%nInventory only; not an iOS import.%n",report.attachmentBytes());
        } catch(Exception error) {
            System.err.println("Rejected: no inventory produced (wrong password, unreadable/unsupported archive, limit, or integrity failure).");
            System.exit(1);
        } finally { Arrays.fill(password,'\0'); }
    }
}
