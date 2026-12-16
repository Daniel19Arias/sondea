"""Genera assets/reservoirs/demo.geojson: franjas de profundidad FICTICIAS para probar el estilo."""
import json, math

CLAT, CLNG = 40.60, -4.00
DEPTHS = [0, 3, 6, 10, 15, 20, 30]
RADII = [1.0, 0.85, 0.70, 0.56, 0.42, 0.28, 0.15]  # fracción del radio mayor

def ring(scale):
    pts = []
    for i in range(65):
        t = 2 * math.pi * (i % 64) / 64
        wob = 1 + 0.15 * math.sin(3 * t) + 0.08 * math.sin(5 * t + 1)
        r = scale * wob
        pts.append([CLNG + r * 0.012 * 1.3 * math.cos(t), CLAT + r * 0.012 * math.sin(t)])
    return pts

feats = []
for i, d in enumerate(DEPTHS):
    rings = [ring(RADII[i])]
    if i + 1 < len(DEPTHS):
        rings.append(list(reversed(ring(RADII[i + 1]))))
    feats.append({"type": "Feature", "properties": {"depth": d},
                  "geometry": {"type": "Polygon", "coordinates": rings}})
out = {"type": "FeatureCollection", "name": "DEMO - datos FICTICIOS", "features": feats}
json.dump(out, open("assets/reservoirs/demo.geojson", "w"))
