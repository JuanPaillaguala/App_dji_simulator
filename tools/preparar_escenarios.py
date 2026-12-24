"""Prepara los escenarios reales (Puerto Montt) para el simulador.

Fuentes abiertas (todas gratuitas, con atribución):
- Relieve: Copernicus DEM GLO-30 (© DLR e.V. 2010-2014 y © Airbus Defence and Space GmbH 2014-2018, provisto por la UE/ESA).
- Cobertura del suelo: ESA WorldCover 10 m 2021 v200 (CC BY 4.0).
- Foto satelital: Copernicus Sentinel-2 L2A (datos modificados de Copernicus Sentinel 2026).
- Edificios y calles: Overture Maps (incluye datos de © colaboradores de OpenStreetMap, ODbL).

Salida por escenario en escenarios/<id>/:
  cerca.dat   float32 alturas (N x N) de la zona cercana, filas de norte a sur, columnas de oeste a este
  suelo.dat   uint8 clase WorldCover (M x M) de la zona cercana
  foto.dat    JPG de la foto satelital de la zona cercana
  lejos.dat   float32 alturas (F x F) del paisaje lejano (volcanes, lago)
  lejos_suelo.dat uint8 clase WorldCover (F x F) del paisaje lejano
  datos.json  tamaños, punto de despegue, edificios y calles en metros locales (x este, z sur)
Uso: python -I tools/preparar_escenarios.py <carpeta de salida>
"""
import json, math, os, sys, io
import numpy as np
import rasterio
from rasterio.warp import reproject, Resampling, transform_bounds
from rasterio.transform import from_bounds as tr_from_bounds
from rasterio.windows import from_bounds
from scipy import ndimage
from PIL import Image
import pyarrow.dataset as ds, pyarrow.fs as pfs, pyarrow.compute as pc
from shapely import wkb
from shapely.geometry import Polygon, MultiPolygon, LineString, box

ESCENARIOS = {
    "costanera": {"nombre": "Costanera", "lat": -41.4736, "lon": -72.9418, "casa": [0, -30]},
    "pelluco": {"nombre": "Pelluco", "lat": -41.4858, "lon": -72.8990, "casa": [-50, 105]},
    "valle_volcanes": {"nombre": "Valle Volcanes", "lat": -41.4580, "lon": -72.9050, "casa": [-60, 0]},
}
NEAR = 2400.0      # m de lado de la zona detallada
NEAR_STEP = 10.0   # m entre puntos del terreno cercano
FAR = 88000.0      # m de lado del paisaje lejano
FAR_STEP = 400.0  # así una línea de la grilla cae justo en el borde de la zona cercana (±1200 m)
FOTO_PX = 1024

DEM = ["https://copernicus-dem-30m.s3.amazonaws.com/Copernicus_DSM_COG_10_S42_00_W073_00_DEM/Copernicus_DSM_COG_10_S42_00_W073_00_DEM.tif",
       "https://copernicus-dem-30m.s3.amazonaws.com/Copernicus_DSM_COG_10_S42_00_W074_00_DEM/Copernicus_DSM_COG_10_S42_00_W074_00_DEM.tif",
       "https://copernicus-dem-30m.s3.amazonaws.com/Copernicus_DSM_COG_10_S41_00_W073_00_DEM/Copernicus_DSM_COG_10_S41_00_W073_00_DEM.tif",
       "https://copernicus-dem-30m.s3.amazonaws.com/Copernicus_DSM_COG_10_S41_00_W074_00_DEM/Copernicus_DSM_COG_10_S41_00_W074_00_DEM.tif"]
LC = "https://esa-worldcover.s3.eu-central-1.amazonaws.com/v200/2021/map/ESA_WorldCover_10m_2021_v200_S42W075_Map.tif"
S2 = "https://sentinel-cogs.s3.us-west-2.amazonaws.com/sentinel-s2-l2a-cogs/18/G/XV/2026/3/S2B_18GXV_20260305_0_L2A/TCI.tif"
OVERTURE = "overturemaps-us-west-2/release/2026-11-18.0"

ROAD_WIDTH = {"motorway": 14, "trunk": 12, "primary": 11, "secondary": 9, "tertiary": 8,
              "residential": 6.5, "unclassified": 6, "living_street": 5, "service": 4,
              "pedestrian": 4, "footway": 2, "cycleway": 2, "path": 1.5, "steps": 2, "track": 3}


def grid_lonlat(lat0, lon0, size, step):
    """Puntos de una grilla local (x este, z sur) en lon/lat."""
    n = int(round(size / step)) + 1
    xs = -size / 2 + np.arange(n) * step
    zs = -size / 2 + np.arange(n) * step
    X, Z = np.meshgrid(xs, zs)
    kx = 111320.0 * math.cos(math.radians(lat0))
    ky = 110574.0
    return lon0 + X / kx, lat0 - Z / ky, n


def to_local(lon, lat, lat0, lon0):
    kx = 111320.0 * math.cos(math.radians(lat0))
    return (lon - lon0) * kx, -(lat - lat0) * 110574.0


def sample(url, lon, lat, order=1, pad=0.01, band=1):
    """Toma valores del raster en los puntos lon/lat (puede leer varios mosaicos)."""
    urls = url if isinstance(url, list) else [url]
    out = np.full(lon.shape, np.nan, dtype=np.float32)
    for u in urls:
        with rasterio.open("/vsicurl/" + u) as s:
            b = (lon.min() - pad, lat.min() - pad, lon.max() + pad, lat.max() + pad)
            sb = s.bounds
            ib = (max(b[0], sb.left), max(b[1], sb.bottom), min(b[2], sb.right), min(b[3], sb.top))
            if ib[0] >= ib[2] or ib[1] >= ib[3]:
                continue
            w = from_bounds(*ib, s.transform).round_offsets().round_lengths()
            a = s.read(band, window=w).astype(np.float32)
            t = s.window_transform(w)
            inv = ~t
            col, row = inv * (lon, lat)
            inside = (col >= -0.5) & (row >= -0.5) & (col <= a.shape[1] - 0.5) & (row <= a.shape[0] - 0.5)
            v = ndimage.map_coordinates(a, [row - 0.5, col - 0.5], order=order, mode="nearest")
            out = np.where(inside & np.isnan(out), v, out)
    return np.nan_to_num(out, nan=0.0)


def foto(lat0, lon0, size, px, urban=None):
    with rasterio.open("/vsicurl/" + S2) as s:
        kx = 111320.0 * math.cos(math.radians(lat0))
        b = (lon0 - size / 2 / kx, lat0 - size / 2 / 110574.0, lon0 + size / 2 / kx, lat0 + size / 2 / 110574.0)
        dst = np.zeros((3, px, px), dtype=np.uint8)
        reproject(rasterio.band(s, [1, 2, 3]), dst, dst_transform=tr_from_bounds(*b, px, px),
                  dst_crs="EPSG:4326", resampling=Resampling.lanczos)
    img = dst.transpose(1, 2, 0).astype(np.float32) / 255.0
    img = np.clip((img - 0.015) * 1.05, 0, 1)
    if urban is not None:
        # En la ciudad la foto muestra techos claros a 10 m por píxel; como las casas se dibujan
        # en 3D, el suelo bajo ellas se tiñe hacia pasto y veredas para que no se vea blanco
        u = np.array(Image.fromarray((urban * 255).astype(np.uint8)).resize((px, px), Image.BILINEAR)) / 255.0
        ground = np.array([0.36, 0.38, 0.32], dtype=np.float32)
        lum = img.mean(axis=2, keepdims=True)
        img = img * (1 - 0.55 * u[..., None]) + (ground * (0.75 + 0.5 * lum)) * 0.55 * u[..., None]
    im = Image.fromarray((img * 255).astype(np.uint8))
    bio = io.BytesIO()
    im.save(bio, "JPEG", quality=88)
    return bio.getvalue()


# Correcciones a mano donde Overture se equivoca, revisadas con noticias de 2026
ALTURA_FIJA = {"Mall Paseo Costanera": 22.0}  # el mapa le da 20 pisos a todo el mall; tiene unos 5
# Hitos que no están bien en el mapa: la torre del Mall Paseo Costanera (30 pisos, unos 130 m,
# obra gruesa detenida desde 2019 y retomada en 2026) se para sobre la ampliación del mall
HITOS = [{"tipo": "torre_obra", "sobre": "Ampliación Mall Costanera", "ancho": 30.0, "fondo": 26.0, "alto": 128.0}]


def overture(theme, typ, cols, bb):
    fs = pfs.S3FileSystem(anonymous=True, region="us-west-2")
    d = ds.dataset(f"{OVERTURE}/theme={theme}/type={typ}/", filesystem=fs, format="parquet")
    F = lambda k: pc.field(("bbox", k))
    f = (F("xmin") > bb[0]) & (F("xmax") < bb[2]) & (F("ymin") > bb[1]) & (F("ymax") < bb[3])
    return d.to_table(filter=f, columns=cols).to_pylist()


def main(out_root):
    # Datos vectoriales para toda la zona de una vez
    all_bb = (-72.98, -41.51, -72.86, -41.43)
    print("Edificios…", flush=True)
    edificios = overture("buildings", "building", ["geometry", "height", "num_floors", "subtype", "class", "names"], all_bb)
    print(len(edificios), "edificios")
    print("Calles…", flush=True)
    calles = overture("transportation", "segment", ["geometry", "subtype", "class"], all_bb)
    print(len(calles), "tramos")
    rng = np.random.default_rng(7)

    for key, e in ESCENARIOS.items():
        lat0, lon0 = e["lat"], e["lon"]
        out = os.path.join(out_root, key)
        os.makedirs(out, exist_ok=True)
        print("==", key, flush=True)

        # Terreno cercano
        lon, lat, n = grid_lonlat(lat0, lon0, NEAR, NEAR_STEP)
        h = sample(DEM, lon, lat, order=3)
        lc_n = int(NEAR / 10) + 1
        lon10, lat10, _ = grid_lonlat(lat0, lon0, NEAR, NEAR / (lc_n - 1))
        lc = sample(LC, lon10, lat10, order=0).astype(np.uint8)
        lc_on_h = sample(LC, lon, lat, order=0).astype(np.uint8)
        # El DEM es de superficie (incluye techos y copas): quitar esos bultos en ciudad y bosque
        opened = ndimage.grey_opening(h, size=(9, 9))
        opened = ndimage.gaussian_filter(opened, 1.5)
        mask = ndimage.gaussian_filter(np.isin(lc_on_h, [10, 50]).astype(np.float32), 2.0)
        h = h * (1 - mask) + np.minimum(h, opened) * mask
        h = ndimage.gaussian_filter(h, 0.8)
        # El mar queda bajo el agua y la orilla baja suave
        water = ndimage.binary_opening(lc_on_h == 80, iterations=1)
        dist = ndimage.distance_transform_edt(~water) * NEAR_STEP
        sea = water & (h < 6)
        h = np.where(sea, -2.5 - np.minimum(ndimage.distance_transform_edt(sea) * NEAR_STEP * 0.05, 6), h)
        shore = (~water) & (dist < 30)
        h = np.where(shore & (h < 2.0), np.maximum(h, 0.4 + dist * 0.02), h)
        h.astype("<f4").tofile(os.path.join(out, "cerca.dat"))
        lc.tofile(os.path.join(out, "suelo.dat"))
        with open(os.path.join(out, "foto.dat"), "wb") as f:
            urban = ndimage.gaussian_filter((lc == 50).astype(np.float32), 1.0)
            f.write(foto(lat0, lon0, NEAR, FOTO_PX, urban))

        # Paisaje lejano
        flon, flat, fn = grid_lonlat(lat0, lon0, FAR, FAR_STEP)
        fh = sample(DEM, flon, flat, order=1)
        flc = sample(LC, flon, flat, order=0).astype(np.uint8)
        fh = np.where((flc == 80) & (fh < 5), -3.0, fh)
        fh.astype("<f4").tofile(os.path.join(out, "lejos.dat"))
        flc.tofile(os.path.join(out, "lejos_suelo.dat"))

        # Edificios y calles dentro de la zona
        half = NEAR / 2 - 5
        zona = box(-half, -half, half, half)
        def local_geom(g):
            import shapely
            return shapely.transform(g, lambda c: np.column_stack(to_local(c[:, 0], c[:, 1], lat0, lon0)))
        bl = []
        hitos = []
        for b in edificios:
            g = local_geom(wkb.loads(b["geometry"]))
            if not g.intersects(zona):
                continue
            g = g.intersection(zona)
            polys = list(g.geoms) if isinstance(g, MultiPolygon) else [g]
            nombre = (b["names"] or {}).get("primary") or ""
            hgt = b["height"] or ((b["num_floors"] or 0) * 3.0) or float(rng.choice([4.5, 5.5, 6.5, 7.5]))
            hgt = ALTURA_FIJA.get(nombre, hgt)
            for hi in HITOS:
                if hi["sobre"] == nombre:
                    c = g.centroid
                    hitos.append({"tipo": hi["tipo"], "x": round(c.x, 1), "z": round(c.y, 1),
                                  "ancho": hi["ancho"], "fondo": hi["fondo"], "alto": hi["alto"]})
            for p in polys:
                if not isinstance(p, Polygon) or p.area < 12:
                    continue
                p = p.simplify(0.6)
                ring = list(p.exterior.coords)[:-1]
                if len(ring) < 3:
                    continue
                bl.append({"p": [round(v, 1) for xy in ring for v in xy], "h": round(min(hgt, 80.0), 1),
                           "c": int(rng.integers(0, 8))})
        rl = []
        for s in calles:
            if s["subtype"] not in ("road", None):
                continue
            g = local_geom(wkb.loads(s["geometry"]))
            g = g.intersection(zona)
            lines = list(g.geoms) if hasattr(g, "geoms") else [g]
            w = ROAD_WIDTH.get(s["class"] or "", 5)
            for ln in lines:
                if not isinstance(ln, LineString) or ln.length < 3:
                    continue
                ln = ln.simplify(0.8)
                rl.append({"p": [round(v, 1) for xy in ln.coords for v in xy[:2]], "w": w,
                           "k": 1 if (s["class"] in ("footway", "path", "cycleway", "steps", "pedestrian", "track")) else 0})
        meta = {"nombre": e["nombre"], "lat": lat0, "lon": lon0, "casa": e["casa"],
                "cerca": {"tam": NEAR, "n": n}, "suelo": {"n": lc_n},
                "lejos": {"tam": FAR, "n": fn},
                "edificios": bl, "calles": rl, "hitos": hitos,
                "creditos": "Relieve: Copernicus DEM. Suelo: ESA WorldCover. Foto: Copernicus Sentinel-2 (2026). Edificios y calles: Overture Maps / © colaboradores de OpenStreetMap."}
        with open(os.path.join(out, "datos.json"), "w") as f:
            json.dump(meta, f, separators=(",", ":"))
        print(key, "edificios", len(bl), "calles", len(rl), "h", float(h.min()), float(h.max()),
              "casa", e["casa"], flush=True)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "escenarios")
