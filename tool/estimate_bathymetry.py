#!/usr/bin/env python3
"""Estima isobatas de un embalse a partir del MDT del IGN (CC BY 4.0).

IMPORTANTE: es una ESTIMACIÓN, no una medición. Prolonga bajo el agua la
pendiente de las laderas (fondo en V) y la limita con la profundidad máxima
junto a la presa. Error esperable: decenas de por ciento. No sirve para
seguridad ni navegación. Las profundidades son relativas al nivel del agua
cuando se hizo el vuelo LiDAR (cota `level`).

Uso:
  python3 tool/estimate_bathymetry.py --id jarosa --name "La Jarosa" \
      --lat 40.66917 --lng -4.12194 --half 2500 \
      --out assets/reservoirs/jarosa.geojson --index assets/reservoirs/index.json
Requiere: pip install pyproj rasterio scipy numpy shapely
"""
import argparse
import json
import math
import subprocess
import tempfile

import numpy as np
import rasterio
from pyproj import Transformer
from rasterio import features
from rasterio.transform import from_origin
from scipy import ndimage as ndi
from shapely.geometry import mapping, shape
from shapely.ops import transform as shp_transform

WCS = ("https://servicios.idee.es/wcs-inspire/mdt?service=WCS&version=2.0.1"
       "&request=GetCoverage&CoverageId=Elevacion25830_5&format=image/tiff"
       "&subset=x({x0},{x1})&subset=y({y0},{y1})")
CELL = 5.0
TILE = 5000
BAND = 3.0


def fetch_dem(cx, cy, half):
    """Descarga el MDT de 5 m por teselas de 5 km alineadas y las une."""
    x0 = int(math.floor((cx - half) / TILE) * TILE)
    x1 = int(math.ceil((cx + half) / TILE) * TILE)
    y0 = int(math.floor((cy - half) / TILE) * TILE)
    y1 = int(math.ceil((cy + half) / TILE) * TILE)
    w = int((x1 - x0) / CELL)
    h = int((y1 - y0) / CELL)
    z = np.full((h, w), np.nan, dtype=np.float32)
    for tx in range(x0, x1, TILE):
        for ty in range(y0, y1, TILE):
            path = tempfile.NamedTemporaryFile(suffix=".tif", delete=False).name
            url = WCS.format(x0=tx, x1=tx + TILE, y0=ty, y1=ty + TILE)
            subprocess.run(["curl", "-sf", "-m", "180", "--retry", "3", "-o", path, url], check=True)
            with rasterio.open(path) as r:
                a = r.read(1).astype(np.float32)
                col = int(round((r.bounds.left - x0) / CELL))
                row = int(round((y1 - r.bounds.top) / CELL))
                hh, ww = a.shape
                z[row:row + hh, col:col + ww] = a
    return z, from_origin(x0, y1, CELL, CELL)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lat", type=float, required=True)
    ap.add_argument("--lng", type=float, required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--half", type=int, default=2500, help="mitad del lado de la ventana (m)")
    ap.add_argument("--level", type=float, help="cota del agua (si no, se detecta)")
    ap.add_argument("--dam-bed", type=float, help="cota del cauce bajo la presa (si no, se detecta)")
    ap.add_argument("--simplify", type=float, default=4.0, help="tolerancia de simplificado (m)")
    ap.add_argument("--id")
    ap.add_argument("--name")
    ap.add_argument("--note", default="")
    ap.add_argument("--index", help="index.json donde añadir o actualizar el embalse")
    a = ap.parse_args()

    to_utm = Transformer.from_crs(4326, 25830, always_xy=True)
    to_wgs = Transformer.from_crs(25830, 4326, always_xy=True)
    cx, cy = to_utm.transform(a.lng, a.lat)

    z, tr = fetch_dem(cx, cy, a.half)
    print("ventana:", z.shape, "NaN:", int(np.isnan(z).sum()))
    z = np.nan_to_num(z, nan=-9999.0)

    gy, gx = np.gradient(z, CELL)
    slope = np.hypot(gx, gy)
    del gx, gy
    flat = (slope < 0.02) & (z > -9000)

    # Cota del agua: la más repetida (a 1 m) entre las celdas planas de toda la ventana.
    if a.level is None:
        vals, cnt = np.unique(np.round(z[flat]), return_counts=True)
        level = float(vals[np.argmax(cnt)])
    else:
        level = a.level
    print("cota del agua:", level)

    m = (np.abs(z - level) < 0.6) & (slope < 0.05)
    lab, n = ndi.label(m)
    sizes = ndi.sum(m, lab, range(1, n + 1))
    lake = ndi.binary_fill_holes(lab == (np.argmax(sizes) + 1))
    area_ha = lake.sum() * CELL * CELL / 1e4
    print("lámina: %.0f ha" % area_ha)

    # Recorta a la caja del lago (+300 m) para ahorrar memoria.
    ys, xs = np.where(lake)
    pad = 60
    r0, r1 = max(ys.min() - pad, 0), min(ys.max() + pad, z.shape[0])
    c0, c1 = max(xs.min() - pad, 0), min(xs.max() + pad, z.shape[1])
    z, slope, lake = z[r0:r1, c0:c1], slope[r0:r1, c0:c1], lake[r0:r1, c0:c1]
    ox, oy = tr * (c0, r0)  # esquina superior izquierda del recorte
    tr = from_origin(ox, oy, CELL, CELL)

    dist, (ir, ic) = ndi.distance_transform_edt(lake, return_indices=True)
    dist *= CELL
    ring = ndi.binary_dilation(lake, iterations=8) & ~ndi.binary_dilation(lake, iterations=1)
    s_ring = np.where(ring, np.clip(slope, 0.05, 1.0), np.nan)
    num = ndi.gaussian_filter(np.nan_to_num(s_ring), 12)
    den = ndi.gaussian_filter((~np.isnan(s_ring)).astype(float), 12)
    s_smooth = np.where(den > 1e-6, num / np.maximum(den, 1e-6), np.nan)
    s_fill = np.nanmedian(s_smooth)
    s_smooth = np.where(np.isnan(s_smooth), s_fill, s_smooth)
    s_lake = s_smooth[ir, ic]
    print("pendiente de ladera mediana: %.2f" % s_fill)

    outer = ndi.binary_dilation(lake, iterations=40) & ~lake & (z > -9000)
    k = np.argmin(np.where(outer, z, np.inf))
    ky, kx = np.unravel_index(k, z.shape)
    bed = a.dam_bed if a.dam_bed is not None else float(z[ky, kx])
    max_depth = level - bed
    print("cauce bajo presa: %.0f m -> profundidad máxima ~%.0f m" % (bed, max_depth))
    if max_depth < 3 or max_depth > 150:
        raise SystemExit("Profundidad máxima poco creíble (%.0f m): revisa la detección." % max_depth)

    rr, cc = np.indices(z.shape)
    d_to_dam = np.hypot(rr - ir[ky, kx], cc - ic[ky, kx]) * CELL
    del rr, cc
    L = d_to_dam[lake].max()
    cap = max_depth * np.clip(1 - d_to_dam / L, 0, 1)
    depth = np.minimum(s_lake * dist, np.maximum(cap, 1.0))
    depth = np.where(lake, np.maximum(depth, 0), 0)
    depth = ndi.gaussian_filter(depth, 1.5) * lake

    levels = np.arange(0, np.ceil(depth.max() / BAND) * BAND + BAND, BAND)
    polys = {}
    for lv in levels:
        mask = (depth >= lv) & lake if lv > 0 else lake
        if not mask.any():
            continue
        geoms = [shape(g) for g, v in features.shapes(
            mask.astype(np.uint8), mask=mask, transform=tr) if v == 1]
        if not geoms:
            continue
        u = geoms[0]
        for g in geoms[1:]:
            u = u.union(g)
        polys[lv] = u.simplify(a.simplify)
    keys = sorted(polys)
    feats = []
    for i, lv in enumerate(keys):
        g = polys[lv]
        if i + 1 < len(keys):
            g = g.difference(polys[keys[i + 1]])
        if g.is_empty:
            continue
        g = shp_transform(lambda x, y, z=None: to_wgs.transform(x, y), g)
        feats.append({"type": "Feature",
                      "properties": {"depth": float(lv), "estimate": True},
                      "geometry": json.loads(json.dumps(mapping(g)))})

    def rnd(o):
        if isinstance(o, float):
            return round(o, 6)
        if isinstance(o, (list, tuple)):
            return [rnd(i) for i in o]
        if isinstance(o, dict):
            return {k: rnd(v) for k, v in o.items()}
        return o

    out = {"type": "FeatureCollection",
           "name": "ESTIMACION por pendiente de laderas (MDT IGN, CC BY 4.0). No es una medicion.",
           "water_level_m": level, "max_depth_m": round(max_depth, 1),
           "area_ha": round(float(area_ha)), "features": rnd(feats)}
    with open(a.out, "w") as f:
        json.dump(out, f, separators=(",", ":"))
    print("bandas:", len(feats), "->", a.out)

    if a.index and a.id and a.name:
        ys, xs = np.where(lake)
        x_w, y_n = tr * (xs.min(), ys.min())
        x_e, y_s = tr * (xs.max() + 1, ys.max() + 1)
        lng_w, lat_s = to_wgs.transform(x_w, y_s)
        lng_e, lat_n = to_wgs.transform(x_e, y_n)
        mg = 0.004
        zoom = 15 if (lat_n - lat_s) < 0.03 else 13 if (lat_n - lat_s) < 0.12 else 12
        entry = {
            "id": a.id, "name": a.name,
            "center": [round((lat_n + lat_s) / 2, 5), round((lng_e + lng_w) / 2, 5)],
            "zoom": zoom,
            "bounds": [[round(lat_s - mg, 4), round(lng_w - mg, 4)],
                       [round(lat_n + mg, 4), round(lng_e + mg, 4)]],
            "isobaths": a.out, "estimated": True,
            "note": ("Isobatas ESTIMADAS a partir del terreno (MDT del IGN), referidas al nivel del "
                     "agua del vuelo LiDAR (cota %d m). No son medidas. %s" % (level, a.note)).strip(),
        }
        idx = json.load(open(a.index))
        idx = [e for e in idx if e["id"] != a.id]
        # El embalse de demostración siempre al final.
        demo = [e for e in idx if e.get("demo")]
        idx = [e for e in idx if not e.get("demo")] + [entry] + demo
        json.dump(idx, open(a.index, "w"), indent=2, ensure_ascii=False)
        print("index.json actualizado:", a.id)


if __name__ == "__main__":
    main()
