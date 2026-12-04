package oneos;

import android.os.Binder;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import java.io.File;
import java.lang.reflect.Method;

public final class ServiceProbe {
    private static final String NAME = "oneos.probe";

    public static void main(String[] args) throws Exception {
        if (args.length != 1) throw new IllegalArgumentException("Specify server or client");
        Class<?> manager = Class.forName("android.os.ServiceManager");
        Method check = manager.getMethod("checkService", String.class);
        if (check.invoke(null, "activity") != null)
            throw new AssertionError("Guest found the host Activity Manager");

        if (args[0].equals("server")) {
            Binder endpoint = new Binder() {
                @Override protected boolean onTransact(int code, Parcel data, Parcel reply, int flags)
                        throws RemoteException {
                    if (code != IBinder.FIRST_CALL_TRANSACTION) return super.onTransact(code, data, reply, flags);
                    reply.writeInt(data.readInt() + 101);
                    return true;
                }
            };
            manager.getMethod("addService", String.class, IBinder.class).invoke(null, NAME, endpoint);
            if (check.invoke(null, NAME) == null) throw new AssertionError("Service registration failed");
            if (!new File("/data/server-ready").createNewFile()) throw new AssertionError("Ready marker existed");
            System.out.println("Java server registered " + NAME + " with the guest stock service manager.");
            Class.forName("com.android.internal.os.BinderInternal").getMethod("joinThreadPool").invoke(null);
            return;
        }

        if (!args[0].equals("client")) throw new IllegalArgumentException("Unknown mode");
        IBinder endpoint = (IBinder) check.invoke(null, NAME);
        if (endpoint == null) throw new AssertionError("Guest service not found by name");
        Parcel request = Parcel.obtain();
        Parcel reply = Parcel.obtain();
        try {
            request.writeInt(23);
            if (!endpoint.transact(IBinder.FIRST_CALL_TRANSACTION, request, reply, 0) || reply.readInt() != 124)
                throw new AssertionError("Wrong Binder reply");
        } finally {
            reply.recycle();
            request.recycle();
        }
        System.out.println("Java client found " + NAME + " by name and got the expected Binder reply.");
    }
}
