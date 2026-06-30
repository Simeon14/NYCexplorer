# Phase 0: the offline street-data pipeline

`build_street_db.py` turns NYC LION centerline data into the bundled, read-only
`Resources/manhattan_streets.sqlite` the app ships. It is a **build-time tool only** — it is
never shipped or run on-device.

## What it does (faithful to `plan_v3.txt`)

1. **Read LION** for Manhattan (`LBoro == 1 OR RBoro == 1`), from either source:
   - `--source arcgis` (default): pages NYC DCP's public **LION FeatureServer** (real data,
     geometry fetched in native EPSG:2263). No multi-hundred-MB download.
   - `--source geojson`: a local LION-shaped GeoJSON (see `make_synthetic_lion.py`), for
     reproducible offline / CI builds.
2. **Row-selection rule (R2.1)** — keep `SegmentTyp ∈ {U, G}` (Undivided, Generic); drop `R`
   (Roadbed, so divided roads like Park Ave are not double-drawn) and the non-physical types.
3. **Street-type filter (R2.3)** — keep `RW_TYPE ∈ {1, 3}` (Street + in-grid road Bridge);
   exclude highways, ramps, alleys, paths, step-streets, driveways, ferries, tunnels, paper.
4. **Marble Hill excluded (R2.5)** — drop `MH_RI_Flag == 'M'` (and the largest-component step
   drops it anyway).
5. **Dedupe by SegmentID (R1.1)** — the source returns some segments as several identical
   rows; SegmentID is the unique key, so we keep one per id (and warn on real conflicts).
6. **Reproject 2263 → 4326, orient fromNode → toNode, geodesic length in meters** (R1.11,
   orientation cross-checked against LION's `XFrom`/`YFrom`).
7. **Largest connected component** — keep the main island; drop detached pieces (Roosevelt
   Island, etc.). A coarse boundary sanity-check is applied (a precise polygon may be passed
   with `--boundary`).
8. **Emit SQLite** — `segments` (+ the R2.9 geometry blob), an `segments_rtree` R*Tree over
   bounding boxes, and a `meta` row holding `streetDataVersion` (R2.6).
9. **Run the Phase 0 spot-checks** and fail the build if any *hard* check fails.

The exact LION codes (`RW_TYPE`, `SegmentTyp`, `MH_RI_Flag`) were confirmed empirically
against the live data — no coded-value domains are published — and are pinned in the
constants at the top of `build_street_db.py`. Note the source returns `RW_TYPE`/`SegmentTyp`
**space-padded**, so they are stripped before comparison.

### The R2.9 geometry blob layout (writer/reader contract)

`encode_geometry_blob()` here and `GeometryBlob` in Swift are the two ends of this contract,
pinned by a cross-language test:

```
little-endian, throughout
uint32   vertexCount
then vertexCount × ( Float64 lon, Float64 lat )   # LON FIRST
```

## Setup

```bash
python3 -m pip install -r tools/requirements.txt   # only pyproj is required
```

## Build the real database

```bash
python3 tools/build_street_db.py --source arcgis -o Resources/manhattan_streets.sqlite
```

Typical result: 36,421 raw → 17,918 after filters → 13,578 unique SegmentIDs → **13,110 in
the main-island component** (~2 MB SQLite). All spot-checks pass. (The plan's "~10–12k"
estimate is a little low because LION splits blocks at mid-block pseudo-nodes; 13,110 is the
real number.)

## Build offline from the synthetic fixture

```bash
python3 tools/make_synthetic_lion.py -o /tmp/synthetic_lion.geojson
python3 tools/build_street_db.py --source geojson --geojson /tmp/synthetic_lion.geojson \
    --src-srs EPSG:4326 -o Resources/manhattan_streets.sqlite
```

The fixture is a small Manhattan-like grid that deliberately contains every spot-check
feature (Park Ave generic + roadbeds, both Central Park drives, an in-grid viaduct, an
`EAST 9 STREET`) and everything that must be filtered out (FDR Drive, a ramp, a step-street,
a paper segment, a Marble Hill segment, and a detached component).

## Note on reproducibility / the "pinned release" (R2.6)

The official LION File Geodatabase zip was not reachable in this environment, so the pipeline
reads the live ArcGIS FeatureServer and records the service's last-edit date as the
`streetDataVersion` (e.g. `LION/ArcGIS item=… lastEdit=2026-06-01 fetched=…`). For a fully
reproducible build, use the synthetic fixture, or extend the pipeline to read a pinned local
`.gdb` (uncomment the geopandas deps in `requirements.txt`).
