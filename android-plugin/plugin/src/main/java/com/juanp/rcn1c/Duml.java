package com.juanp.rcn1c;

/** Armado de mensajes DUML v1 de DJI (CRC8 semilla 0x77, CRC16 semilla 0x3692, ambos reflejados). */
final class Duml {
    private Duml() {
    }

    static int crc8(byte[] d, int off, int len) {
        int c = 0x77;
        for (int i = off; i < off + len; i++) {
            c ^= d[i] & 0xFF;
            for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? (c >>> 1) ^ 0x8C : c >>> 1;
        }
        return c & 0xFF;
    }

    static int crc16(byte[] d, int off, int len) {
        int c = 0x3692;
        for (int i = off; i < off + len; i++) {
            c ^= d[i] & 0xFF;
            for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? (c >>> 1) ^ 0x8408 : c >>> 1;
        }
        return c & 0xFFFF;
    }

    static byte[] build(int src, int dst, int seq, int type, int set, int id, byte[] payload) {
        int n = 13 + payload.length;
        byte[] f = new byte[n];
        f[0] = 0x55;
        f[1] = (byte) (n & 0xFF);
        f[2] = (byte) (((n >> 8) & 0x03) | 0x04);
        f[3] = (byte) crc8(f, 0, 3);
        f[4] = (byte) src;
        f[5] = (byte) dst;
        f[6] = (byte) seq;
        f[7] = (byte) (seq >> 8);
        f[8] = (byte) type;
        f[9] = (byte) set;
        f[10] = (byte) id;
        System.arraycopy(payload, 0, f, 11, payload.length);
        int c = crc16(f, 0, n - 2);
        f[n - 2] = (byte) c;
        f[n - 1] = (byte) (c >> 8);
        return f;
    }
}
