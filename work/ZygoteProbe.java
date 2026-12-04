package oneos;

import android.os.Process;
import android.system.Os;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;

public final class ZygoteProbe {
    public static void main(String[] args) throws Exception {
        if (Process.myUid() != 2000) throw new AssertionError("Expected the test shell UID");
        try (FileInputStream in = new FileInputStream("/data/probe-output/marker")) {
            if (in.read() != 'Z' || in.read() != -1) throw new AssertionError("Not running in the guest root");
        }
        int parent = Os.getppid();
        if (parent < 2) throw new AssertionError("Missing guest Zygote parent");
        String result = Process.myPid() + ":" + parent + ":" + Process.myUid() + "\n";
        try (FileOutputStream out = new FileOutputStream("/data/probe-output/child")) {
            out.write(result.getBytes(StandardCharsets.US_ASCII));
        }
    }
}
