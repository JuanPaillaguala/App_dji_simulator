package com.juanp.rcn1c;

import android.app.Activity;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.hardware.usb.UsbAccessory;
import android.hardware.usb.UsbDevice;
import android.hardware.usb.UsbInterface;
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
public class Rcn1cPlugin extends GodotPlugin implements Rcn1cUsbReader.Listener, Rcn1cAoaReader.Listener {
    private static final String ACTION_USB_PERMISSION = "com.juanp.rcn1c.USB_PERMISSION";

    private Rcn1cUsbReader reader;
    private Rcn1cAoaReader aoa;
    private volatile float[] state = new float[9];
    private volatile int lastButtons = 0x1000;
    private long rateWindowStart = 0L;
    private int rateCount = 0;
    private volatile float rate = 0f;
    private int requestedAccessory = 0;
    private volatile long lastFrameNs = 0L;
    private volatile String status = "Sin conectar";
    private int requestedFor = -1;
    private EarthView earth;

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

    /** Devuelve "started", "running", "permission", "no_device", "accessory" o "error". */
    @UsedByGodot
    public String connectController() {
        try {
            UsbManager manager = usbManager();
            if (manager == null) {
                status = "USB no disponible";
                return "error";
            }
            if ((reader != null && reader.isRunning()) || (aoa != null && aoa.isRunning())) return "running";
            UsbDevice device = Rcn1cUsbReader.findDji(manager);
            if (device == null) {
                requestedFor = -1;
                UsbAccessory[] acc = manager.getAccessoryList();
                if (acc != null && acc.length > 0) {
                    return connectAccessory(manager, acc[0]);
                }
                requestedAccessory = 0;
                status = "No se ve el control por USB";
                return "no_device";
            }
            if (!manager.hasPermission(device)) {
                if (requestedFor != device.getDeviceId()) {
                    requestedFor = device.getDeviceId();
                    Activity activity = getActivity();
                    int flags = Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0;
                    PendingIntent pending = PendingIntent.getBroadcast(activity, 1,
                            new Intent(ACTION_USB_PERMISSION).setPackage(activity.getPackageName()), flags);
                    manager.requestPermission(device, pending);
                    status = "Acepta el permiso USB en la pantalla";
                } else {
                    status = "Falta el permiso USB: desconecta y vuelve a conectar el control";
                }
                return "permission";
            }
            reader = new Rcn1cUsbReader(manager, this);
            return reader.start(device) ? "started" : "error";
        } catch (Throwable t) {
            status = "Error: " + t;
            return "error";
        }
    }

    /** El control actúa como host y el teléfono como accesorio (como con la app oficial). */
    private String connectAccessory(UsbManager manager, UsbAccessory accessory) {
        if (!manager.hasPermission(accessory)) {
            int key = accessory.hashCode();
            if (requestedAccessory != key) {
                requestedAccessory = key;
                Activity activity = getActivity();
                int flags = Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0;
                PendingIntent pending = PendingIntent.getBroadcast(activity, 2,
                        new Intent(ACTION_USB_PERMISSION).setPackage(activity.getPackageName()), flags);
                manager.requestPermission(accessory, pending);
                status = "Acepta el permiso para usar el control";
            } else {
                status = "Falta el permiso: desconecta y vuelve a conectar el control";
            }
            return "permission";
        }
        aoa = new Rcn1cAoaReader(manager, this);
        return aoa.start(accessory) ? "started" : "error";
    }

    /** Lista de dispositivos USB que ve el teléfono, para diagnosticar la conexión. */
    @UsedByGodot
    public String listDevices() {
        try {
            UsbManager manager = usbManager();
            if (manager == null) return "USB no disponible";
            StringBuilder sb = new StringBuilder();
            for (UsbDevice d : manager.getDeviceList().values()) {
                sb.append(String.format("%04X:%04X %s %s · interfaces:",
                        d.getVendorId(), d.getProductId(),
                        d.getManufacturerName() == null ? "" : d.getManufacturerName(),
                        d.getProductName() == null ? "" : d.getProductName()));
                for (int i = 0; i < d.getInterfaceCount(); i++) {
                    UsbInterface it = d.getInterface(i);
                    sb.append(' ').append(it.getInterfaceClass());
                }
                sb.append(manager.hasPermission(d) ? " · permiso sí" : " · permiso no").append('\n');
            }
            UsbAccessory[] acc = manager.getAccessoryList();
            if (acc != null) {
                for (UsbAccessory a : acc) {
                    sb.append("Accesorio: ").append(a.getManufacturer()).append(' ').append(a.getModel()).append('\n');
                }
            }
            return sb.length() == 0 ? "El teléfono no ve ningún dispositivo USB" : sb.toString().trim();
        } catch (Throwable t) {
            return "Error: " + t;
        }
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
        if (aoa != null) aoa.stop();
    }

    @UsedByGodot
    public boolean isActive() {
        boolean on = (reader != null && reader.isRunning()) || (aoa != null && aoa.isRunning());
        return on && System.nanoTime() - lastFrameNs < 1_000_000_000L;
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
        float[] s = state.clone();
        s[7] = rate;
        s[8] = isActive() ? 1f : 0f;
        return s;
    }

    private void publish(int lx, int ly, int rx, int ry, int wheel, int buttons) {
        if (buttons < 0) buttons = lastButtons;  // la respuesta a la consulta no trae botones
        lastButtons = buttons;
        float[] s = new float[9];
        s[0] = norm(lx);
        s[1] = norm(ly);
        s[2] = norm(rx);
        s[3] = norm(ry);
        s[4] = norm(wheel);
        s[5] = buttons;
        s[6] = (buttons & 0x3000) >> 12;
        state = s;
        long now = System.nanoTime();
        lastFrameNs = now;
        rateCount++;
        if (now - rateWindowStart >= 1_000_000_000L) {
            rate = rateCount * 1e9f / (now - rateWindowStart);
            rateCount = 0;
            rateWindowStart = now;
        }
    }

    @Override
    public void onSticks(int lx, int ly, int rx, int ry, int wheel, int buttons) {
        publish(lx, ly, rx, ry, wheel, buttons);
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
    public void onFrame(Rcn1cUsbReader.Frame f) {
        publish(f.rawLx, f.rawLy, f.rawRx, f.rawRy, f.rawCamera, f.buttonMask);
    }

    @Override
    public void onStopped(String reason) {
        status = "Desconectado: " + reason;
    }

    // ------------------------------------------------------------ modo Google Earth

    private EarthView earth() {
        if (earth == null && getActivity() != null) earth = new EarthView(getActivity());
        return earth;
    }

    /** Abre la vista web con los modelos 3D de Google. place: costanera, pelluco o valle_volcanes. */
    @UsedByGodot
    public void openEarth(String token, String place, String mode) {
        EarthView e = earth();
        if (e != null) e.show(token, place, mode);
    }

    @UsedByGodot
    public void closeEarth() {
        if (earth != null) earth.close();
    }

    @UsedByGodot
    public boolean isEarthOpen() {
        return earth != null && earth.isOpen();
    }

    /** Palancas ya procesadas por la app, en JSON: {t, y, p, r, g, mode, tk, cam}. */
    @UsedByGodot
    public void setEarthInput(String json) {
        if (earth != null) earth.setInput(json);
    }

    @Override
    public void onMainDestroy() {
        if (reader != null) reader.stop();
        if (aoa != null) aoa.stop();
    }
}
