package oneos;

import android.os.IBinder;
import android.os.Parcel;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;

public final class ArtProbe {
    private static final int REQUEST = 0x12345abc;

    public static void main(String[] args) throws Exception {
        try (FileInputStream in = new FileInputStream("/data/guest-marker")) {
            if (in.read() != 'G' || in.read() != -1) throw new AssertionError("Guest /data marker mismatch");
        }
        if (new File("/data/local/tmp").exists() || new File("/dev/vndbinder").exists()) {
            throw new AssertionError("Unexpected host paths in guest");
        }
        Object handle = Class.forName("com.android.internal.os.BinderInternal")
                .getMethod("getContextObject").invoke(null);
        if (!(handle instanceof IBinder)) throw new AssertionError("No private Binder context manager");
        Parcel request = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
            request.writeInt(REQUEST);
            if (!((IBinder) handle).transact(IBinder.FIRST_CALL_TRANSACTION, request, reply, 0)
                    || reply.readInt() != (REQUEST ^ 0x5a5a5a5a)) {
                throw new AssertionError("Unexpected private Binder reply");
            }
        } finally {
            reply.recycle();
            request.recycle();
        }
        try (FileOutputStream out = new FileOutputStream("/data/guest-written")) {
            out.write("art-and-binder".getBytes(StandardCharsets.UTF_8));
        }
        System.out.println("ART guest: private /data read/write and private Binder reply verified.");
    }
}
