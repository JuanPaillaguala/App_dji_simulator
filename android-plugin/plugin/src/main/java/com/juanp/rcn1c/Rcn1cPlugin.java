package com.juanp.rcn1c;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.hardware.usb.UsbDevice;
import android.media.MediaScannerConnection;
import android.hardware.usb.UsbManager;
import android.os.Build;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

/**
 * Plugin de Godot que lee el control DJI RC-N1C conectado por USB-C (OTG).
 * Desde GDScript: Engine.get_singleton("Rcn1c").
 */
public class Rcn1cPlugin extends GodotPlugin implements Rcn1cUsbReader.Listener {
    private static final String ACTION_USB_PERMISSION = "com.juanp.rcn1c.USB_PERMISSION";

    private Rcn1cUsbReader reader;
    private volatile Rcn1cUsbReader.Frame last;
    private volatile long lastFrameNs = 0L;
    private volatile String status = "Sin conectar";

    public Rcn1cPlugin(Godot godot) {
        super(godot);
    }

    @Override
    public String getPluginName() {
        return "Rcn1c";
    }

    private UsbManager usbManager() {
        Activity activity = getActivity();
        return activity == null ? null : (UsbManager) activity.getSystemService(Context.USB_SERVICE);
    }

    /** Devuelve "started", "running", "permission", "no_device" o "error". */
    @UsedByGodot
    public String connectController() {
        UsbManager manager = usbManager();
        if (manager == null) {
            status = "USB no disponible";
            return "error";
        }
        if (reader != null && reader.isRunning()) return "running";
        UsbDevice device = Rcn1cUsbReader.findDji(manager);
        if (device == null) {
            status = "No se encontró el control";
            return "no_device";
        }
        if (!manager.hasPermission(device)) {
            Activity activity = getActivity();
            int flags = Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0;
            PendingIntent pending = PendingIntent.getBroadcast(activity, 1,
                    new Intent(ACTION_USB_PERMISSION).setPackage(activity.getPackageName()), flags);
            manager.requestPermission(device, pending);
            status = "Acepta el permiso USB";
            return "permission";
        }
        reader = new Rcn1cUsbReader(manager, this);
        return reader.start(device) ? "started" : "error";
    }

    /** Avisa a la galería de Android que hay una foto nueva. */
    @UsedByGodot
    public void scanFile(String path) {
        Activity activity = getActivity();
        if (activity != null) {
            MediaScannerConnection.scanFile(activity, new String[]{path}, new String[]{"image/jpeg"}, null);
        }
    }

    @UsedByGodot
    public void disconnectController() {
        if (reader != null) reader.stop();
    }

    @UsedByGodot
    public boolean isActive() {
        return reader != null && reader.isRunning()
                && System.nanoTime() - lastFrameNs < 500_000_000L;
    }

    @UsedByGodot
    public String getStatus() {
        return status;
    }

    /**
     * [lx, ly, rx, ry, rueda, botones, modo, paquetes/s, activo].
     * Ejes en -1..1: valor alto = palanca arriba o a la derecha. Modo: 0 Sport, 1 Normal, 2 Cine.
     */
    @UsedByGodot
    public float[] getState() {
        Rcn1cUsbReader.Frame f = last;
        if (f == null) return new float[9];
        return new float[]{
                norm(f.rawLx), norm(f.rawLy), norm(f.rawRx), norm(f.rawRy), norm(f.rawCamera),
                f.buttonMask, f.mode, f.packetsPerSecond, isActive() ? 1f : 0f};
    }

    private static float norm(int raw) {
        float v = (raw - Rcn1cUsbReader.RAW_CENTER) / 660f;
        return Math.max(-1f, Math.min(1f, v));
    }

    @Override
    public void onStatus(String message) {
        status = message;
    }

    @Override
    public void onFrame(Rcn1cUsbReader.Frame frame) {
        last = frame;
        lastFrameNs = System.nanoTime();
    }

    @Override
    public void onStopped(String reason) {
        status = "Desconectado: " + reason;
    }

    @Override
    public void onMainDestroy() {
        if (reader != null) reader.stop();
    }
}
