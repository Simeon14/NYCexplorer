#!/usr/bin/env python3
"""Generate a small synthetic LION-shaped GeoJSON (EPSG:4326).

This is a known-answer fixture for the Phase 0 pipeline: it lets `build_street_db.py` run
fully offline (no network) and deterministically, and it deliberately includes every Phase 0
spot-check feature plus the things that MUST be filtered out:

  * an undivided street grid (SegmentTyp U, RW_TYPE 1), incl. "EAST 9 STREET";
  * "PARK AVENUE" as a divided road — one Generic centerline (kept) PLUS Roadbed rows
    (dropped, so it is not doubled), per R2.1;
  * Central Park "EAST DRIVE" and "WEST DRIVE" as two separate undivided roadways;
  * an in-grid "PARK AVENUE VIADUCT" (RW_TYPE 3, kept, R2.3);
  * "FDR DRIVE" (RW_TYPE 2 highway) and a ramp/step-street/paper segment — all dropped;
  * a "MARBLE HILL AVENUE" segment flagged MH_RI_Flag = 'M' — dropped (R2.5);
  * a detached "ISLAND ROAD" component — dropped by the largest-connected-component step.

Usage:
    python3 tools/make_synthetic_lion.py -o synthetic_lion.geojson
    python3 tools/build_street_db.py --source geojson --geojson synthetic_lion.geojson \
        --src-srs EPSG:4326 -o Resources/manhattan_streets.sqlite
"""
from __future__ import annotations

import argparse
import json

BASE_LON, BASE_LAT = -73.9750, 40.7800
DLON, DLAT = 0.0018, 0.0014          # ~150 m steps
COLS, ROWS = 6, 6

_features: list[dict] = []
_next_id = 1000


def _lon(c: float) -> float: return BASE_LON + c * DLON
def _lat(r: float) -> float: return BASE_LAT + r * DLAT
def _node(c: int, r: int) -> int: return 10_000 + r * 100 + c


def add(name, segtyp, rwtype, node_from, node_to, coords, mh=" ", feat="0"):
    global _next_id
    sid = _next_id
    _next_id += 1
    _features.append({
        "type": "Feature",
        "properties": {
            "SegmentID": str(sid), "PhysicalID": sid, "Street": name,
            "SegmentTyp": segtyp, "RW_TYPE": rwtype, "FeatureTyp": feat,
            "TrafDir": "T", "MH_RI_Flag": mh, "LBoro": 1, "RBoro": 1,
            "NodeIDFrom": str(node_from), "NodeIDTo": str(node_to),
            "XFrom": coords[0][0], "YFrom": coords[0][1],
            "XTo": coords[-1][0], "YTo": coords[-1][1],
        },
        "geometry": {"type": "LineString", "coordinates": [[x, y] for x, y in coords]},
    })
    return sid


def build():
    street_name = {r: f"EAST {r * 5 + 4} STREET" for r in range(ROWS)}   # incl. EAST 9 STREET (r=1)

    for r in range(ROWS):
        for c in range(COLS):
            # Horizontal street segment c -> c+1 (undivided side streets).
            if c < COLS - 1:
                add(street_name[r], "U", "1", _node(c, r), _node(c + 1, r),
                    [(_lon(c), _lat(r)), (_lon(c + 1), _lat(r))])
            # Vertical avenue segment r -> r+1.
            if r < ROWS - 1:
                if c == 2:
                    # PARK AVENUE: keep the single Generic centerline (R2.1)...
                    add("PARK AVENUE", "G", "1", _node(c, r), _node(c, r + 1),
                        [(_lon(c), _lat(r)), (_lon(c), _lat(r + 1))])
                    # ...plus two Roadbed rows that MUST be dropped (no double-draw).
                    add("PARK AVENUE", "R", "1", _node(c, r), _node(c, r + 1),
                        [(_lon(c) - 0.0002, _lat(r)), (_lon(c) - 0.0002, _lat(r + 1))])
                    add("PARK AVENUE", "R", "1", _node(c, r), _node(c, r + 1),
                        [(_lon(c) + 0.0002, _lat(r)), (_lon(c) + 0.0002, _lat(r + 1))])
                else:
                    add(f"AVENUE {c}", "U", "1", _node(c, r), _node(c, r + 1),
                        [(_lon(c), _lat(r)), (_lon(c), _lat(r + 1))])

    # In-grid viaduct (RW_TYPE 3), wired into two real grid nodes so it stays connected.
    add("PARK AVENUE VIADUCT", "U", "3", _node(2, 4), _node(2, 5),
        [(_lon(2), _lat(4)), (_lon(2), _lat(5))])

    # Central Park East/West drives: separate undivided roadways, tied into the grid.
    add("WEST DRIVE", "U", "1", _node(1, 2), _node(1, 3),
        [(_lon(1), _lat(2)), (_lon(1.2), _lat(2.5)), (_lon(1), _lat(3))])
    add("EAST DRIVE", "U", "1", _node(3, 2), _node(3, 3),
        [(_lon(3), _lat(2)), (_lon(2.8), _lat(2.5)), (_lon(3), _lat(3))])

    # --- Things that MUST be filtered out -------------------------------------------------
    add("FDR DRIVE", "U", "2", _node(5, 0), _node(5, 1),               # highway (RW_TYPE 2)
        [(_lon(5), _lat(0)), (_lon(5), _lat(1))])
    add("FDR DRIVE RAMP", "U", "9", _node(5, 1), _node(5, 2),          # ramp (RW_TYPE 9)
        [(_lon(5), _lat(1)), (_lon(5.3), _lat(1.5))])
    add("WEST 215 STEP STREET", "U", "7", _node(0, 5), _node(0, 6),    # step-street (RW_TYPE 7)
        [(_lon(0), _lat(5)), (_lon(0), _lat(6))])
    add("PAPER STREET", "U", "12", _node(4, 5), _node(5, 5),           # non-physical (RW_TYPE 12)
        [(_lon(4), _lat(5)), (_lon(5), _lat(5))])
    add("ADMIN BOUNDARY", "E", "1", _node(0, 0), _node(0, 1),          # non-physical SegmentTyp
        [(_lon(0), _lat(0)), (_lon(-0.2), _lat(0.5))])
    add("MARBLE HILL AVENUE", "U", "1", 90001, 90002,                  # Marble Hill (R2.5)
        [(_lon(0), _lat(20)), (_lon(0), _lat(21))], mh="M")

    # A detached component (Roosevelt-Island-like): valid street type, but unreachable from
    # the grid -> dropped by the largest-connected-component step.
    add("ISLAND ROAD", "U", "1", 80001, 80002,
        [(_lon(12), _lat(0)), (_lon(12), _lat(1))])
    add("ISLAND ROAD", "U", "1", 80002, 80003,
        [(_lon(12), _lat(1)), (_lon(12), _lat(2))])

    return {"type": "FeatureCollection", "features": _features}


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="Write a synthetic LION-shaped GeoJSON (EPSG:4326).")
    ap.add_argument("--output", "-o", default="synthetic_lion.geojson")
    args = ap.parse_args(argv)
    fc = build()
    with open(args.output, "w") as fh:
        json.dump(fc, fh)
    print(f"Wrote {len(fc['features'])} synthetic LION features to {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
