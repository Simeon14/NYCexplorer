#!/usr/bin/env python3
"""Phase 0 offline pipeline: NYC LION centerline -> bundled ``manhattan_streets.sqlite``.

This is a build-time tool; it is NOT shipped in the app. It is the single source that
produces the read-only street graph the app bundles. Everything here follows plan_v3.txt:

  * Keep BOROCODE = 1 (Manhattan); here that is ``LBoro == 1 OR RBoro == 1``.
  * Row-selection rule (R2.1): keep ``SegmentTyp in {U, G}`` (Undivided, Generic);
    drop ``R`` (Roadbed) so divided roads are not double-drawn, and drop the
    non-physical segment types.
  * Street-type filter (R2.3): keep ``RW_TYPE in {1, 3}`` (Street + in-grid road Bridge);
    exclude highways, ramps, alleys, paths, step-streets, driveways, ferries, tunnels,
    non-physical/paper segments.
  * Marble Hill excluded (R2.5): drop ``MH_RI_Flag == 'M'`` (and the largest-connected-
    component step drops it anyway, since it attaches to the Bronx, not the island).
  * Reproject geometry 2263 -> 4326, orient each segment fromNode -> toNode, compute
    geodesic length in meters (R1.11).
  * Build the node graph, keep the LARGEST CONNECTED COMPONENT (the main island).
  * Emit SQLite: ``segments`` + an R*Tree over bounding boxes + a ``meta`` row holding the
    pinned ``streetDataVersion`` (R2.6). Geometry is stored as the R2.9 blob.
  * Run the Phase 0 step-7 spot-checks and fail loudly if any hard check fails.

LION attribute codes were confirmed empirically against the live data (no coded-value
domains are published), and the exact values are pinned in the constants below. Note that
``RW_TYPE``/``SegmentTyp`` come back space-padded from the source, so we strip them.

Sources (``--source``):
  * ``arcgis`` (default): page NYC DCP's public LION FeatureServer (real data, no
    multi-hundred-MB download). Geometry is fetched in native EPSG:2263.
  * ``geojson``: read a local LION-shaped GeoJSON (used by the synthetic fixture in
    ``make_synthetic_lion.py`` for offline / CI builds and known-answer spot-checks).
"""
from __future__ import annotations

import argparse
import datetime as _dt
import json
import sqlite3
import struct
import sys
import urllib.parse
import urllib.request
from dataclasses import dataclass, field

from pyproj import Geod, Transformer

# --- Filter constants (R2.1 / R2.3 / R2.5), confirmed against live LION ------------------

KEEP_RW_TYPE = {"1", "3"}            # Street, Bridge (R2.3)
PARK_PATH_RW_TYPE = "6"              # Path/Trail — included only inside Central Park (below)
KEEP_SEGMENT_TYPE = {"U", "G"}       # Undivided, Generic (R2.1); drop R + non-physical
MARBLE_HILL_FLAG = "M"               # MH_RI_Flag value for Marble Hill (R2.5)

# Central Park as a (lon, lat) parallelogram — the four corners (CPW/5th Ave × 59th/110th).
# RW_TYPE 6 paths whose centroid falls inside are kept so the park's footpaths (Bridle Path,
# Reservoir Loop, Bethesda Terrace, …) become selectable; they share nodes with the park
# drives, so they stay attached to the main connected component.
CENTRAL_PARK_POLYGON = [
    (-73.9819, 40.7681),   # SW — Central Park West & 59th (Columbus Circle)
    (-73.9732, 40.7644),   # SE — Fifth Ave & 59th (Grand Army Plaza)
    (-73.9536, 40.7968),   # NE — Fifth Ave & 110th (Duke Ellington Circle)
    (-73.9582, 40.8005),   # NW — Central Park West & 110th (Frederick Douglass Circle)
]

LION_ARCGIS_URL = ("https://services5.arcgis.com/GfwWNkhOj9bNBqoJ/arcgis/rest/services"
                   "/LION/FeatureServer/0")
LION_SRS = "EPSG:2263"               # NAD83 / New York Long Island (ftUS)
WGS84 = "EPSG:4326"

# Only the attributes the pipeline needs (keeps the ArcGIS payload small).
LION_FIELDS = [
    "Street", "SegmentID", "PhysicalID", "NodeIDFrom", "NodeIDTo",
    "RW_TYPE", "SegmentTyp", "TrafDir", "FeatureTyp", "MH_RI_Flag",
    "LBoro", "RBoro", "XFrom", "YFrom", "XTo", "YTo",
]

_GEOD = Geod(ellps="WGS84")


# --- Normalized record -------------------------------------------------------------------

@dataclass
class LionRecord:
    segment_id: int
    physical_id: int | None
    name: str | None
    trafdir: str | None
    rw_type: str
    segment_type: str
    feature_type: str
    mh_flag: str
    lboro: int | None
    rboro: int | None
    node_from: int
    node_to: int
    from_xy: tuple[float, float]     # in source SRS, used only to orient the geometry
    coords_src: list[tuple[float, float]]   # vertices in source SRS

    # Filled in by process():
    coords_wgs84: list[tuple[float, float]] = field(default_factory=list)  # (lon, lat)
    length_m: float = 0.0


def _to_int(value) -> int | None:
    if value is None:
        return None
    s = str(value).strip()
    if s == "":
        return None
    try:
        return int(s)
    except ValueError:
        return int(float(s))


def _clean(value) -> str:
    return "" if value is None else str(value).strip()


# --- Sources -----------------------------------------------------------------------------

def _http_json(url: str, params: dict) -> dict:
    full = url + "?" + urllib.parse.urlencode(params)
    with urllib.request.urlopen(full, timeout=120) as resp:
        return json.load(resp)


def arcgis_version_string() -> str:
    """A best-effort pinned-version string for the live service (R2.6)."""
    meta = _http_json(LION_ARCGIS_URL, {"f": "json"})
    edit = (meta.get("editingInfo") or {}).get("lastEditDate")
    item = meta.get("serviceItemId", "?")
    stamp = ""
    if edit:
        try:
            stamp = _dt.datetime.fromtimestamp(edit / 1000, _dt.UTC).strftime("%Y-%m-%d")
        except (OverflowError, ValueError, TypeError):
            stamp = str(edit)
    fetched = _dt.datetime.now(_dt.UTC).strftime("%Y-%m-%d")
    return f"LION/ArcGIS item={item} lastEdit={stamp} fetched={fetched}"


def iter_arcgis_records(page_size: int, limit: int | None):
    """Page the LION FeatureServer for Manhattan, yielding raw Esri-JSON features."""
    where = "(LBoro=1 OR RBoro=1)"
    offset = 0
    total = 0
    while True:
        data = _http_json(LION_ARCGIS_URL + "/query", {
            "where": where,
            "outFields": ",".join(LION_FIELDS),
            "returnGeometry": "true",
            "outSR": "2263",                 # native; we reproject ourselves (plan step 4)
            "f": "json",
            "resultOffset": offset,
            "resultRecordCount": page_size,
            "orderByFields": "OBJECTID",
        })
        feats = data.get("features", [])
        if not feats:
            break
        for f in feats:
            yield _record_from_esri(f)
            total += 1
            if limit and total >= limit:
                return
        if not data.get("exceededTransferLimit") and len(feats) < page_size:
            break
        offset += len(feats)


def _record_from_esri(feature: dict) -> LionRecord | None:
    attrs = feature.get("attributes", {})
    geom = feature.get("geometry") or {}
    paths = geom.get("paths") or []
    if not paths:
        return None
    coords = [(float(x), float(y)) for path in paths for (x, y) in path]
    seg_id = _to_int(attrs.get("SegmentID"))
    node_from = _to_int(attrs.get("NodeIDFrom"))
    node_to = _to_int(attrs.get("NodeIDTo"))
    if seg_id is None or node_from is None or node_to is None:
        return None
    return LionRecord(
        segment_id=seg_id,
        physical_id=_to_int(attrs.get("PhysicalID")),
        name=(_clean(attrs.get("Street")) or None),
        trafdir=(_clean(attrs.get("TrafDir")) or None),
        rw_type=_clean(attrs.get("RW_TYPE")),
        segment_type=_clean(attrs.get("SegmentTyp")),
        feature_type=_clean(attrs.get("FeatureTyp")),
        mh_flag=_clean(attrs.get("MH_RI_Flag")),
        lboro=_to_int(attrs.get("LBoro")),
        rboro=_to_int(attrs.get("RBoro")),
        node_from=node_from,
        node_to=node_to,
        from_xy=(float(attrs["XFrom"]), float(attrs["YFrom"])),
        coords_src=coords,
    )


def iter_geojson_records(path: str):
    """Read a local LION-shaped GeoJSON (properties carry LION attribute names)."""
    with open(path) as fh:
        fc = json.load(fh)
    for feat in fc.get("features", []):
        p = feat.get("properties", {})
        g = feat.get("geometry") or {}
        if g.get("type") != "LineString":
            continue
        coords = [(float(x), float(y)) for (x, y, *_) in g["coordinates"]]
        seg_id = _to_int(p.get("SegmentID"))
        node_from = _to_int(p.get("NodeIDFrom"))
        node_to = _to_int(p.get("NodeIDTo"))
        if seg_id is None or node_from is None or node_to is None:
            continue
        from_xy = (float(p.get("XFrom", coords[0][0])), float(p.get("YFrom", coords[0][1])))
        yield LionRecord(
            segment_id=seg_id,
            physical_id=_to_int(p.get("PhysicalID")),
            name=(_clean(p.get("Street")) or None),
            trafdir=(_clean(p.get("TrafDir")) or None),
            rw_type=_clean(p.get("RW_TYPE")),
            segment_type=_clean(p.get("SegmentTyp")),
            feature_type=_clean(p.get("FeatureTyp")),
            mh_flag=_clean(p.get("MH_RI_Flag")),
            lboro=_to_int(p.get("LBoro")),
            rboro=_to_int(p.get("RBoro")),
            node_from=node_from,
            node_to=node_to,
            from_xy=from_xy,
            coords_src=coords,
        )


# --- Filtering + geometry ----------------------------------------------------------------

def passes_filter(rec: LionRecord, include_park_paths: bool) -> bool:
    if rec is None:
        return False
    if not (rec.lboro == 1 or rec.rboro == 1):       # BOROCODE = 1 (R-scope)
        return False
    is_street = rec.rw_type in KEEP_RW_TYPE                                  # R2.3
    is_park_path = include_park_paths and rec.rw_type == PARK_PATH_RW_TYPE   # Central-Park paths
    if not (is_street or is_park_path):
        return False
    if rec.segment_type not in KEEP_SEGMENT_TYPE:    # R2.1
        return False
    if rec.mh_flag == MARBLE_HILL_FLAG:              # R2.5
        return False
    if len(rec.coords_src) < 2:
        return False
    return True


def is_in_central_park(rec: LionRecord) -> bool:
    """Centroid-in-polygon test against CENTRAL_PARK_POLYGON (WGS84 coords required)."""
    coords = rec.coords_wgs84
    if not coords:
        return False
    lon, lat = coords[len(coords) // 2]
    return _point_in_polygon(lon, lat, CENTRAL_PARK_POLYGON)


def finalize_geometry(rec: LionRecord, transformer: Transformer) -> None:
    """Orient fromNode -> toNode, reproject to 4326, compute geodesic length (plan step 4)."""
    coords = rec.coords_src
    # Orient so vertex 0 is the from-node end, using the LION XFrom/YFrom attributes.
    fx, fy = rec.from_xy
    d_first = (coords[0][0] - fx) ** 2 + (coords[0][1] - fy) ** 2
    d_last = (coords[-1][0] - fx) ** 2 + (coords[-1][1] - fy) ** 2
    if d_last < d_first:
        coords = list(reversed(coords))
    lons, lats = transformer.transform([c[0] for c in coords], [c[1] for c in coords])
    rec.coords_wgs84 = list(zip(lons, lats))
    rec.length_m = _GEOD.line_length(lons, lats)


# --- Graph: largest connected component (plan step 5) ------------------------------------

class _UnionFind:
    def __init__(self):
        self.parent: dict[int, int] = {}

    def find(self, x: int) -> int:
        self.parent.setdefault(x, x)
        root = x
        while self.parent[root] != root:
            root = self.parent[root]
        while self.parent[x] != root:        # path compression
            self.parent[x], x = root, self.parent[x]
        return root

    def union(self, a: int, b: int) -> None:
        ra, rb = self.find(a), self.find(b)
        if ra != rb:
            self.parent[ra] = rb


def dedupe_by_segment_id(records: list[LionRecord]) -> tuple[list[LionRecord], dict]:
    """Collapse rows sharing a SegmentID (R1.1: SegmentID is THE unique key).

    The source returns some segments as several identical rows (same from/to nodes and
    PhysicalID, different OBJECTID). We keep one per SegmentID and flag the rare case
    where two rows with the same id disagree on their endpoints, which would mean the key
    assumption is violated.
    """
    unique: dict[int, LionRecord] = {}
    collapsed = 0
    conflicts = 0
    for rec in records:
        prev = unique.get(rec.segment_id)
        if prev is None:
            unique[rec.segment_id] = rec
        else:
            collapsed += 1
            if (prev.node_from, prev.node_to) != (rec.node_from, rec.node_to):
                conflicts += 1
    return list(unique.values()), {"collapsed": collapsed, "conflicts": conflicts}


def largest_component(records: list[LionRecord]) -> tuple[list[LionRecord], dict]:
    uf = _UnionFind()
    for rec in records:
        uf.union(rec.node_from, rec.node_to)
    sizes: dict[int, int] = {}
    for rec in records:
        root = uf.find(rec.node_from)
        sizes[root] = sizes.get(root, 0) + 1
    if not sizes:
        return [], {"components": 0, "largest": 0}
    main_root = max(sizes, key=sizes.get)
    kept = [r for r in records if uf.find(r.node_from) == main_root]
    info = {"components": len(sizes), "largest": sizes[main_root],
            "dropped_to_component": len(records) - len(kept)}
    return kept, info


# --- Boundary sanity check (R2.5) --------------------------------------------------------

# Coarse main-island lon/lat envelope (EXCLUDES Marble Hill, which sits north of ~40.875).
# Marble Hill is already removed by MH_RI_Flag + the largest-component step; this is the
# belt-and-suspenders sanity check the plan calls for. A precise boundary polygon may be
# supplied via --boundary to tighten it.
MAIN_ISLAND_ENVELOPE = dict(min_lon=-74.030, max_lon=-73.900, min_lat=40.695, max_lat=40.880)
MARBLE_HILL_STREET_HINTS = ("MARBLE HILL", "WEST 225 STREET", "WEST 228 STREET")


def boundary_sanity(records: list[LionRecord], boundary_path: str | None) -> list[str]:
    problems: list[str] = []
    env = MAIN_ISLAND_ENVELOPE
    polygon = _load_boundary(boundary_path) if boundary_path else None
    outside_env = 0
    outside_poly = 0
    for rec in records:
        lon, lat = rec.coords_wgs84[len(rec.coords_wgs84) // 2]
        if not (env["min_lon"] <= lon <= env["max_lon"] and env["min_lat"] <= lat <= env["max_lat"]):
            outside_env += 1
        if polygon is not None and not _point_in_polygon(lon, lat, polygon):
            outside_poly += 1
    if outside_env:
        problems.append(f"{outside_env} segments fall outside the main-island envelope")
    if polygon is not None and outside_poly:
        problems.append(f"{outside_poly} segments fall outside the supplied boundary polygon")
    return problems


def _load_boundary(path: str):
    with open(path) as fh:
        gj = json.load(fh)
    geom = gj["features"][0]["geometry"] if gj.get("type") == "FeatureCollection" else gj
    if geom["type"] == "Polygon":
        return geom["coordinates"][0]
    if geom["type"] == "MultiPolygon":
        return max((poly[0] for poly in geom["coordinates"]), key=len)
    raise ValueError("boundary must be a (Multi)Polygon")


def _point_in_polygon(lon: float, lat: float, ring) -> bool:
    inside = False
    n = len(ring)
    j = n - 1
    for i in range(n):
        xi, yi = ring[i][0], ring[i][1]
        xj, yj = ring[j][0], ring[j][1]
        if ((yi > lat) != (yj > lat)) and (lon < (xj - xi) * (lat - yi) / (yj - yi) + xi):
            inside = not inside
        j = i
    return inside


# --- SQLite emission (plan step 6, blob per R2.9) ----------------------------------------

def encode_geometry_blob(coords_wgs84: list[tuple[float, float]]) -> bytes:
    """R2.9 layout: little-endian uint32 count, then count x (Float64 lon, Float64 lat)."""
    out = bytearray(struct.pack("<I", len(coords_wgs84)))
    for lon, lat in coords_wgs84:
        out += struct.pack("<dd", lon, lat)     # LON FIRST
    return bytes(out)


def write_sqlite(path: str, records: list[LionRecord], version: str, report: dict) -> None:
    con = sqlite3.connect(path)
    try:
        con.executescript("""
            DROP TABLE IF EXISTS segments;
            DROP TABLE IF EXISTS segments_rtree;
            DROP TABLE IF EXISTS meta;
            CREATE TABLE segments(
                segmentID INTEGER PRIMARY KEY,
                physicalID INTEGER,
                name TEXT,
                trafdir TEXT,             -- RESERVED for future one-way routing (R2-polish)
                length_m REAL NOT NULL,
                fromNode INTEGER NOT NULL,
                toNode INTEGER NOT NULL,
                geom_blob BLOB NOT NULL   -- R2.9 layout
            );
            CREATE VIRTUAL TABLE segments_rtree USING rtree(
                id, minLon, maxLon, minLat, maxLat
            );
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
        """)
        seg_rows = []
        rtree_rows = []
        for rec in records:
            blob = encode_geometry_blob(rec.coords_wgs84)
            seg_rows.append((rec.segment_id, rec.physical_id, rec.name, rec.trafdir,
                             rec.length_m, rec.node_from, rec.node_to, blob))
            lons = [c[0] for c in rec.coords_wgs84]
            lats = [c[1] for c in rec.coords_wgs84]
            rtree_rows.append((rec.segment_id, min(lons), max(lons), min(lats), max(lats)))
        con.executemany(
            "INSERT INTO segments VALUES (?,?,?,?,?,?,?,?)", seg_rows)
        con.executemany(
            "INSERT INTO segments_rtree VALUES (?,?,?,?,?)", rtree_rows)
        meta = {"streetDataVersion": version,
                "builtAt": _dt.datetime.now(_dt.UTC).isoformat(),
                "segmentCount": str(len(records)),
                "pipeline": "build_street_db.py",
                "report": json.dumps(report)}
        con.executemany("INSERT INTO meta VALUES (?,?)", list(meta.items()))
        con.commit()
        con.execute("VACUUM")
        con.commit()
    finally:
        con.close()


# --- Spot-checks (Phase 0 step 7) --------------------------------------------------------

def _by_name(records, name):
    return [r for r in records if (r.name or "").upper() == name]


def spot_checks(records: list[LionRecord]) -> list[tuple[str, bool, str, bool]]:
    checks: list[tuple[str, bool, str, bool]] = []

    def add(label, ok, detail="", hard=True):
        checks.append((label, ok, detail, hard))

    park = _by_name(records, "PARK AVENUE")
    add("Park Ave present", len(park) > 0, f"{len(park)} segments")
    # Not doubled: keeping {U,G} means no Roadbed rows survive for divided roads.
    add("Park Ave not doubled (no roadbeds kept)",
        all(r.segment_type in KEEP_SEGMENT_TYPE for r in park), "all kept rows are U/G")

    east = _by_name(records, "EAST DRIVE")
    west = _by_name(records, "WEST DRIVE")
    add("Central Park East Drive present", len(east) > 0, f"{len(east)} segments")
    add("Central Park West Drive present", len(west) > 0, f"{len(west)} segments")

    side = _by_name(records, "EAST 9 STREET") or _by_name(records, "WEST 100 STREET")
    add("Known undivided side street present", len(side) > 0,
        f"{len(side)} segments ({side[0].name if side else 'n/a'})")

    viaduct = [r for r in records if r.rw_type == "3"]
    add("In-grid road bridge/viaduct present (RW_TYPE=3)", len(viaduct) > 0,
        f"{len(viaduct)} bridge segments")

    park_paths = [r for r in records if r.rw_type == PARK_PATH_RW_TYPE]
    add("Central Park footpaths present", len(park_paths) > 0,
        f"{len(park_paths)} path segments", hard=False)

    add("FDR Drive absent", len(_by_name(records, "FDR DRIVE")) == 0)
    add("West Side Highway absent", len(_by_name(records, "WEST SIDE HIGHWAY")) == 0)
    # Marble Hill absent.
    mh = [r for r in records if r.mh_flag == MARBLE_HILL_FLAG
          or any(h in (r.name or "").upper() for h in MARBLE_HILL_STREET_HINTS)]
    add("Marble Hill absent", len(mh) == 0, f"{len(mh)} Marble-Hill-like segments")

    ids = [r.segment_id for r in records]
    add("SegmentIDs unique", len(ids) == len(set(ids)),
        f"{len(ids)} ids, {len(set(ids))} unique")

    n = len(records)
    # Informational, not a hard gate: real Manhattan lands ~13k; synthetic fixtures are tiny.
    add("Total street count in a sane range", 8000 <= n <= 22000,
        f"{n} segments (plan estimate ~10-12k)", hard=False)

    return checks


# --- Driver ------------------------------------------------------------------------------

def build(args) -> int:
    print(f"[1/6] Reading LION from source '{args.source}' ...")
    if args.source == "arcgis":
        raw = list(iter_arcgis_records(args.max_record_count, args.limit))
        src_srs = "EPSG:2263"
        version = args.version or arcgis_version_string()
    else:
        raw = list(iter_geojson_records(args.geojson))
        src_srs = args.src_srs
        version = args.version or f"synthetic-geojson:{args.geojson}"
    raw = [r for r in raw if r is not None]
    print(f"      fetched {len(raw)} raw segments")

    print("[2/6] Applying BOROCODE=1 + R2.1 + R2.3 + R2.5 filters ...")
    kept = [r for r in raw if passes_filter(r, args.park_paths)]
    print(f"      {len(kept)} segments after attribute filters"
          + (" (incl. Central Park path candidates)" if args.park_paths else ""))
    kept, dedup = dedupe_by_segment_id(kept)
    print(f"      collapsed {dedup['collapsed']} duplicate-id rows -> {len(kept)} unique SegmentIDs"
          + (f"  (WARNING: {dedup['conflicts']} id conflicts with differing endpoints!)"
             if dedup["conflicts"] else ""))

    print(f"[3/6] Reprojecting {src_srs} -> {WGS84}, orienting, geodesic length ...")
    transformer = Transformer.from_crs(src_srs, WGS84, always_xy=True)
    for rec in kept:
        finalize_geometry(rec, transformer)

    if args.park_paths:
        before = len(kept)
        kept = [r for r in kept if r.rw_type != PARK_PATH_RW_TYPE or is_in_central_park(r)]
        dropped = before - len(kept)
        park_kept = sum(1 for r in kept if r.rw_type == PARK_PATH_RW_TYPE)
        print(f"      Central Park paths: kept {park_kept} inside the park, dropped {dropped} RW6 outside")

    print("[4/6] Keeping the largest connected component (main island) ...")
    kept, comp = largest_component(kept)
    print(f"      {comp['components']} components; kept largest with {comp['largest']} segments; "
          f"dropped {comp.get('dropped_to_component', 0)}")

    problems = boundary_sanity(kept, args.boundary)
    for p in problems:
        print(f"      [boundary] WARNING: {p}")

    print("[5/6] Running Phase 0 spot-checks ...")
    checks = spot_checks(kept)
    hard_fail = False
    for label, ok, detail, hard in checks:
        flag = "PASS" if ok else ("FAIL" if hard else "warn")
        if not ok and hard:
            hard_fail = True
        print(f"      [{flag}] {label}{(' — ' + detail) if detail else ''}")

    report = {"raw": len(raw), "kept": len(kept), "dedupe": dedup, "components": comp,
              "spotChecks": {label: ok for label, ok, _, _ in checks}}

    print(f"[6/6] Writing {args.output} (version: {version}) ...")
    write_sqlite(args.output, kept, version, report)
    print(f"      wrote {len(kept)} segments")

    if hard_fail and not args.allow_spotcheck_failure:
        print("\nERROR: one or more spot-checks FAILED (see above).", file=sys.stderr)
        return 2
    print("\nDone.")
    return 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="Build the bundled Manhattan street SQLite from LION.")
    ap.add_argument("--output", "-o", default="Resources/manhattan_streets.sqlite")
    ap.add_argument("--source", choices=["arcgis", "geojson"], default="arcgis")
    ap.add_argument("--geojson", help="LION-shaped GeoJSON path (when --source geojson)")
    ap.add_argument("--src-srs", default="EPSG:4326", help="source SRS for --source geojson")
    ap.add_argument("--boundary", help="optional main-island boundary (Multi)Polygon GeoJSON (R2.5)")
    ap.add_argument("--version", help="override the recorded streetDataVersion (R2.6)")
    ap.add_argument("--max-record-count", type=int, default=2000)
    ap.add_argument("--limit", type=int, help="cap raw segments (debugging)")
    ap.add_argument("--allow-spotcheck-failure", action="store_true",
                    help="write the DB even if spot-checks fail (debugging)")
    ap.add_argument("--no-park-paths", dest="park_paths", action="store_false",
                    help="exclude Central Park footpaths (RW_TYPE 6); they are included by default")
    ap.set_defaults(park_paths=True)
    args = ap.parse_args(argv)
    if args.source == "geojson" and not args.geojson:
        ap.error("--source geojson requires --geojson PATH")
    return build(args)


if __name__ == "__main__":
    raise SystemExit(main())
