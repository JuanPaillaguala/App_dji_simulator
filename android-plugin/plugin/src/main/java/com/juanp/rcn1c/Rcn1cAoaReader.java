package com.juanp.rcn1c;

import android.hardware.usb.UsbAccessory;
import android.hardware.usb.UsbManager;
import android.os.ParcelFileDescriptor;
import android.os.Process;

import java.io.FileDescriptor;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;

/**
 * Lee el RC-N1C cuando el control actúa como "host" y el teléfono como accesorio USB
 * (modo Android Open Accessory, el mismo que usa la app oficial).
 *
 * Datos del protocolo (hechos públicos, implementación propia):
 *  - Cada mensaje viaja envuelto en bloques "55 CC <canal> 57" + largo (u32 LE), rellenados a 512 bytes.
 *    Canal 0x49 = mensajes DUML, canal 0x4A = vídeo.
 *  - El control envía sus palancas como DUML set 0x06 id 0x05 (unas 9 veces por segundo):
 *    alabeo, cabeceo, gas, guiñada, rueda y switches (u16 LE, 364..1684, centro 1024).
 *  - Además se le pregunta el estado de las palancas (set 0x06 id 0x01) para recibirlo más seguido.
 */
public final class Rcn1cAoaReader {
    public interface Listener {
        void onStatus(String message);
        /** lx, ly, rx, ry, rueda en crudo (364..1684); botones con el formato del lector VCOM. */
        void onSticks(int lx, int ly, int rx, int ry, int wheel, int buttons);
        void onStopped(String reason);
    }

    private static final int BLOCK = 512;
    private static final int CH_DUML = 0x49;

    private final UsbManager manager;
    private final Listener listener;
    private volatile boolean running;
    private final Object lifeLock = new Object();   // abrir/cerrar (nunca se tiene durante una escritura)
    private final Object writeLock = new Object();  // escrituras al control
    private ParcelFileDescriptor pfd;
    private Thread rxThread;
    private Thread txThread;
    private volatile FileOutputStream out;
    private boolean stoppedReported;
    private int seq = 0x3500;
    // Diagnóstico: qué llega desde el control
    private long bytesIn = 0;
    private int dumlIn = 0;
    private int sticksIn = 0;
    private final java.util.LinkedHashSet<String> seen = new java.util.LinkedHashSet<>();
    private long lastReport = 0;

    public Rcn1cAoaReader(UsbManager manager, Listener listener) {
        this.manager = manager;
        this.listener = listener;
    }

    public boolean isRunning() {
        return running;
    }

    public boolean start(UsbAccessory accessory) {
        final FileInputStream in;
        synchronized (lifeLock) {
            if (running) return true;
            pfd = manager.openAccessory(accessory);
            if (pfd == null) {
                listener.onStatus("No se pudo abrir el control (¿está abierta DJI Fly? ciérrala)");
                return false;
            }
            FileDescriptor fd = pfd.getFileDescriptor();
            in = new FileInputStream(fd);
            out = new FileOutputStream(fd);
            stoppedReported = false;
            running = true;
        }
        listener.onStatus("RC-N1C conectado (modo accesorio)");
        rxThread = new Thread(() -> rxLoop(in), "rcn1c-aoa-rx");
        txThread = new Thread(this::txLoop, "rcn1c-aoa-tx");
        rxThread.start();
        txThread.start();
        return true;
    }

    /** Detiene la lectura sin esperar a que termine una escritura trabada. */
    public void stop() {
        running = false;
        closeFd();
        Thread rx = rxThread, tx = txThread;
        if (rx != null) rx.interrupt();
        if (tx != null) tx.interrupt();
    }

    /** Cierra el canal USB (se puede llamar varias veces). Así el control se puede volver a abrir. */
    private void closeFd() {
        ParcelFileDescriptor p;
        synchronized (lifeLock) {
            p = pfd;
            pfd = null;
            out = null;
        }
        if (p != null) {
            try {
                p.close();
            } catch (IOException ignored) {
            }
        }
    }

    // ---------- Recepción ----------

    private void rxLoop(FileInputStream in) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_DISPLAY);
        byte[] buf = new byte[65536];
        byte[] acc = new byte[262144];
        int accLen = 0;
        String reason = "Desconectado";
        try {
            while (running) {
                int n = in.read(buf);
                if (n < 0) {
                    reason = "El control se desconectó";
                    break;
                }
                if (n == 0) continue;
                bytesIn += n;
                report();
                if (accLen + n > acc.length) accLen = 0;
                System.arraycopy(buf, 0, acc, accLen, n);
                accLen += n;
                int used = parseBlocks(acc, accLen);
                if (used > 0) {
                    System.arraycopy(acc, used, acc, 0, accLen - used);
                    accLen -= used;
                }
            }
        } catch (Throwable t) {
            reason = t.getMessage() == null ? t.getClass().getSimpleName() : t.getMessage();
        } finally {
            running = false;
            closeFd();
            boolean report;
            synchronized (lifeLock) {
                report = !stoppedReported;
                stoppedReported = true;
            }
            if (report) listener.onStopped(reason);
        }
    }

    /** Recorre los bloques completos; devuelve cuántos bytes se consumieron. */
    private int parseBlocks(byte[] b, int len) {
        int j = 0;
        while (j < len) {
            // Buscar la cabecera 55 CC xx 57
            if (len - j < 8) break;
            if ((b[j] & 0xFF) != 0x55 || (b[j + 1] & 0xFF) != 0xCC || (b[j + 3] & 0xFF) != 0x57) {
                j++;
                continue;
            }
            int ch = b[j + 2] & 0xFF;
            long bodyLen = u32(b, j + 4);
            if (bodyLen < 0 || bodyLen > 200000) {
                j++;
                continue;
            }
            int end = j + 8 + (int) bodyLen;
            if (end > len) break;  // bloque incompleto: esperar más datos
            if (ch == CH_DUML) handleDumlBlock(b, j + 8, (int) bodyLen);
            j = end;
            int pad = (BLOCK - (j % BLOCK)) % BLOCK;
            // El relleno puede no haber llegado todavía; si es cero, se salta
            int k = j;
            while (k < len && k < j + pad && b[k] == 0) k++;
            j = k;
        }
        return j;
    }

    /** Un bloque puede traer varios mensajes DUML seguidos: se leen todos. */
    private void handleDumlBlock(byte[] b, int off, int len) {
        int p = off, end = off + len;
        while (end - p >= 13) {
            int n = handleDuml(b, p, end - p);
            p += n > 0 ? n : 1;  // si el mensaje no es válido, buscar el siguiente 0x55
        }
    }

    /** Decodifica un mensaje DUML; devuelve su largo, o 0 si no es válido. */
    private int handleDuml(byte[] b, int off, int len) {
        if (len < 13 || (b[off] & 0xFF) != 0x55) return 0;
        int n = ((b[off + 1] & 0xFF) | ((b[off + 2] & 0xFF) << 8)) & 0x3FF;
        if (n > len || n < 13) return 0;
        if (Duml.crc8(b, off, 3) != (b[off + 3] & 0xFF)) return 0;
        if (Duml.crc16(b, off, n - 2) != u16(b, off + n - 2)) return 0;
        int src = b[off + 4] & 0xFF;
        int dst = b[off + 5] & 0xFF;
        int frameSeq = u16(b, off + 6);
        int type = b[off + 8] & 0xFF;
        int set = b[off + 9] & 0xFF;
        int id = b[off + 10] & 0xFF;
        int p = off + 11;
        int plen = n - 13;
        dumlIn++;
        if (seen.size() < 8) seen.add(String.format("%02X/%02X", set, id));

        if (set == 0x06 && id == 0x05 && plen >= 12) {
            int roll = u16(b, p), pitch = u16(b, p + 2), throttle = u16(b, p + 4);
            int yaw = u16(b, p + 6), wheel = u16(b, p + 8), sw = u16(b, p + 10);
            int tail = plen > 12 ? (b[p + 12] & 0xFF) : 0;
            int buttons = (sw & 0x3000) | ((sw & 0x0800) != 0 ? 0x0080 : 0) | ((tail & 0x10) != 0 ? 0x0002 : 0);
            sticksIn++;
            listener.onSticks(yaw, throttle, roll, pitch, wheel, buttons);
        } else if (set == 0x06 && id == 0x01 && (type & 0x80) != 0 && n == 38) {
            // Respuesta a la consulta de palancas: mismo formato que por el puerto VCOM
            int rx = u16(b, off + 13), ry = u16(b, off + 16), ly = u16(b, off + 19);
            int lx = u16(b, off + 22), wheel = u16(b, off + 25);
            sticksIn++;
            listener.onSticks(lx, ly, rx, ry, wheel, -1);
        }

        // Confirmar los mensajes que piden confirmación
        if ((type & 0x60) != 0 && (type & 0x80) == 0) {
            send(Duml.build(dst, src, frameSeq, 0x80, set, id, new byte[]{0}));
        }
        return n;
    }

    private void report() {
        long now = System.currentTimeMillis();
        if (now - lastReport < 1000) return;
        lastReport = now;
        listener.onStatus(String.format("RC-N1C (modo accesorio): %d KB recibidos, %d mensajes, %d de palancas. Tipos: %s",
                bytesIn / 1024, dumlIn, sticksIn, seen.isEmpty() ? "ninguno" : String.join(" ", seen)));
    }

    // ---------- Envío ----------

    private void txLoop() {
        // Activar el modo simulador (igual que el lector VCOM) para que conteste las consultas seguido
        seq = (seq + 1) & 0xFFFF;
        send(Duml.build(0x0a, 0x06, seq, 0x40, 0x06, 0x24, new byte[]{1}));
        while (running) {
            seq = (seq + 1) & 0xFFFF;
            send(Duml.build(0x0a, 0x06, seq, 0x40, 0x06, 0x01, new byte[0]));
            try {
                Thread.sleep(20);
            } catch (InterruptedException e) {
                return;
            }
        }
    }

    private void send(byte[] frame) {
        if (!running) return;
        int total = 8 + frame.length;
        int padded = total + (BLOCK - total % BLOCK) % BLOCK;
        byte[] w = new byte[padded];
        w[0] = 0x55;
        w[1] = (byte) 0xCC;
        w[2] = (byte) CH_DUML;
        w[3] = 0x57;
        w[4] = (byte) frame.length;
        w[5] = (byte) (frame.length >> 8);
        System.arraycopy(frame, 0, w, 8, frame.length);
        synchronized (writeLock) {
            FileOutputStream o = out;
            if (o == null) return;
            try {
                o.write(w);
            } catch (IOException e) {
                stop();  // cierra el canal; el hilo de lectura avisa la desconexión
            }
        }
    }

    private static int u16(byte[] b, int o) {
        return (b[o] & 0xFF) | ((b[o + 1] & 0xFF) << 8);
    }

    private static long u32(byte[] b, int o) {
        return (b[o] & 0xFFL) | ((b[o + 1] & 0xFFL) << 8) | ((b[o + 2] & 0xFFL) << 16) | ((b[o + 3] & 0xFFL) << 24);
    }
}
