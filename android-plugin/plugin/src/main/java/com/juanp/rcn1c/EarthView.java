package com.juanp.rcn1c;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.graphics.Color;
import android.view.KeyEvent;
import android.view.ViewGroup;
import android.webkit.JavascriptInterface;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.widget.FrameLayout;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;

/**
 * Modo Google Earth: una vista web encima del juego con CesiumJS y los modelos 3D de Google
 * (vía Cesium ion). La app le pasa las palancas ya procesadas (RC-N1C, mando) por el puente "Bridge".
 */
class EarthView {
    // Base https inventada: así la página puede pedir CesiumJS y los modelos a otros sitios con CORS.
    private static final String BASE_URL = "https://simulador-mini.local/earth/";

    private final Activity activity;
    private WebView web;
    private volatile String input = "{}";
    private volatile String token = "";
    private volatile boolean open = false;

    EarthView(Activity activity) {
        this.activity = activity;
    }

    boolean isOpen() {
        return open;
    }

    void setInput(String json) {
        input = json;
    }

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    void show(String tok, String place, String mode) {
        token = tok == null ? "" : tok;
        open = true;
        activity.runOnUiThread(() -> {
            if (web != null) return;
            String html;
            try {
                html = readAsset("earth/index.html");
            } catch (Exception e) {
                html = "<html><body style='color:white;background:black'>No se encontró la página: " + e + "</body></html>";
            }
            web = new WebView(activity);
            web.setBackgroundColor(Color.BLACK);
            WebSettings s = web.getSettings();
            s.setJavaScriptEnabled(true);
            s.setDomStorageEnabled(true);
            s.setMediaPlaybackRequiresUserGesture(false);
            s.setCacheMode(WebSettings.LOAD_DEFAULT);
            web.setWebChromeClient(new WebChromeClient());
            web.addJavascriptInterface(new Bridge(), "Bridge");
            web.setFocusable(true);
            web.setFocusableInTouchMode(true);
            web.setOnKeyListener((v, keyCode, event) -> {
                if (keyCode == KeyEvent.KEYCODE_BACK) {
                    if (event.getAction() == KeyEvent.ACTION_UP) close();
                    return true;  // el botón Atrás cierra este modo, no la app
                }
                return false;
            });
            activity.addContentView(web, new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
            String query = "?place=" + safe(place) + "&mode=" + safe(mode);
            // La página lee la clave por el puente, para que no quede en ninguna dirección web
            web.loadDataWithBaseURL(BASE_URL + "index.html" + query, html,
                    "text/html", "utf-8", null);
            web.requestFocus();
        });
    }

    void close() {
        activity.runOnUiThread(() -> {
            if (web != null) {
                ViewGroup parent = (ViewGroup) web.getParent();
                if (parent != null) parent.removeView(web);
                web.destroy();
                web = null;
            }
            open = false;
        });
    }

    private static String safe(String v) {
        return v == null ? "" : v.replaceAll("[^A-Za-z0-9_]", "");
    }

    private String readAsset(String path) throws Exception {
        try (InputStream in = activity.getAssets().open(path)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            return out.toString("UTF-8");
        }
    }

    private class Bridge {
        @JavascriptInterface
        public String input() {
            return input;
        }

        @JavascriptInterface
        public String token() {
            return token;
        }

        @JavascriptInterface
        public void close() {
            EarthView.this.close();
        }
    }
}
