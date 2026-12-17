#!/usr/bin/env python3
"""Estima isobatas de un embalse a partir del MDT del IGN (CC BY 4.0).

IMPORTANTE: es una ESTIMACIÓN, no una medición. Prolonga bajo el agua la
pendiente de las laderas (fondo en V) y la limita con la profundidad máxima
junto a la presa. Error esperable: decenas de por ciento. No sirve para
seguridad ni navegación. Las profundidades son relativas al nivel del agua
cuando se hizo el vuelo LiDAR (cota `level`).

Uso:
  python3 tool/estimate_bathymetry.py --lat 40.66917 --lng -4.12194 \
      --out assets/reservoirs/jarosa.geojson
Requiere: pip install pyproj rasterio scipy numpy shapely
"""
import argparse
import json
import subprocess
import tempfile

import numpy as np
import rasterio
from pyproj import Transformer
from rasterio import features
from scipy import ndimage as ndi
from shapely.geometry import mapping, shape
from shapely.ops import transform as shp_transform

WCS = ("https://servicios.idee.es/wcs-inspire/mdt?service=WCS&version=2.0.1"
       "&request=GetCoverage&CoverageId=Elevacion25830_5&format=image/tiff"
       "&subset=x({x0},{x1})&subset=y({y0},{y1})")
CELL = 5.0
BAND = 3.0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lat", type=float, required=True)
    ap.add_argument("--lng", type=float, required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--half", type=int, default=2500, help="mitad del lado (m)")
    ap.add_argument("--level", type=float, help="cota del agua (si no, se detecta)")
    ap.add_argument("--dam-bed", type=float, help="cota del cauce bajo la presa (si no, se detecta)")
    a = ap.parse_args()

    to_utm = Transformer.from_crs(4326, 25830, always_xy=True)
    to_wgs = Transformer.from_crs(25830, 4326, always_xy=True)
    cx, cy = to_utm.transform(a.lng, a.lat)
    cx, cy = round(cx), round(cy)

    tif = tempfile.NamedTemporaryFile(suffix=".tif", delete=False).name
    url = WCS.format(x0=cx - a.half, x1=cx + a.half, y0=cy - a.half, y1=cy + a.half)
    subprocess.run(["curl", "-sf", "-m", "120", "-o", tif, url], check=True)
    with rasterio.open(tif) as r:
        z = r.read(1).astype(float)
        tr = r.transform

    gy, gx = np.gradient(z, CELL)
    slope = np.hypot(gx, gy)
    flat = slope < 0.02

    # Cota del agua: la más repetida entre celdas planas a menos de 1,5 km del centro.
    rr, cc = np.indices(z.shape)
    px, py = tr * (cc + 0.5, rr + 0.5)
    near = np.hypot(px - cx, py - cy) < 1500
    if a.level is None:
        vals, cnt = np.unique(np.round(z[flat & near]), return_counts=True)
        level = float(vals[np.argmax(cnt)])
    else:
        level = a.level
    print("cota del agua:", level)

    m = (np.abs(z - level) < 0.6) & (slope < 0.05)
    lab, n = ndi.label(m)
    sizes = ndi.sum(m, lab, range(1, n + 1))
    lake = ndi.binary_fill_holes(lab == (np.argmax(sizes) + 1))
    print("lámina: %.1f ha" % (lake.sum() * CELL * CELL / 1e4))

    # Distancia a la orilla y pendiente de ladera junto a ella.
    dist, (ir, ic) = ndi.distance_transform_edt(lake, return_indices=True)
    dist *= CELL
    ring = ndi.binary_dilation(lake, iterations=8) & ~ndi.binary_dilation(lake, iterations=1)
    s_ring = np.where(ring, np.clip(slope, 0.05, 1.0), np.nan)
    num = ndi.gaussian_filter(np.nan_to_num(s_ring), 12)
    den = ndi.gaussian_filter((~np.isnan(s_ring)).astype(float), 12)
    s_smooth = np.where(den > 1e-6, num / np.maximum(den, 1e-6), np.nan)
    s_fill = np.nanmedian(s_smooth)
    s_smooth = np.where(np.isnan(s_smooth), s_fill, s_smooth)
    s_lake = s_smooth[ir, ic]  # pendiente de la orilla más cercana
    print("pendiente de ladera mediana: %.2f" % s_fill)

    # Presa: punto del lago más cercano al terreno más bajo del entorno inmediato.
    outer = ndi.binary_dilation(lake, iterations=40) & ~lake
    k = np.argmin(np.where(outer, z, np.inf))
    ky, kx = np.unravel_index(k, z.shape)
    bed = a.dam_bed if a.dam_bed is not None else float(z[ky, kx])
    max_depth = level - bed
    print("cauce bajo presa: %.0f m -> profundidad máxima ~%.0f m" % (bed, max_depth))

    d_to_dam = np.hypot(rr - ir[ky, kx], cc - ic[ky, kx]) * CELL
    L = d_to_dam[lake].max()
    cap = max_depth * np.clip(1 - d_to_dam / L, 0, 1)
    depth = np.minimum(s_lake * dist, np.maximum(cap, 1.0))
    depth = np.where(lake, np.maximum(depth, 0), 0)
    depth = ndi.gaussian_filter(depth, 1.5) * lake

    feats = []
    prev = None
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
        polys[lv] = u.simplify(4.0)
    keys = sorted(polys)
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
           "features": rnd(feats)}
    with open(a.out, "w") as f:
        json.dump(out, f, separators=(",", ":"))
    print("bandas:", len(feats), "->", a.out)


if __name__ == "__main__":
    main()
