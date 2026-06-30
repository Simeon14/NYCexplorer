#!/usr/bin/env python3
"""Fetch NYC subway station points and write the bundled Resources/subway_stations.json.

Source: the MTA "Subway Stations" dataset on data.ny.gov (GTFS parent stations). We keep the
Manhattan stations (one marker per station) with their name, served lines, and coordinate.
Build-time tool; not shipped.
"""
from __future__ import annotations

import argparse
import json
import urllib.parse
import urllib.request

SOURCE = "https://data.ny.gov/resource/39hk-dx4f.json"


def fetch(borough: str) -> list[dict]:
    params = {
        "borough": borough,
        "$limit": "5000",
        "$select": "stop_name,gtfs_latitude,gtfs_longitude,daytime_routes,structure",
    }
    url = SOURCE + "?" + urllib.parse.urlencode(params)
    with urllib.request.urlopen(url, timeout=60) as resp:
        rows = json.load(resp)

    stations: list[dict] = []
    for row in rows:
        try:
            lat = float(row["gtfs_latitude"])
            lon = float(row["gtfs_longitude"])
        except (KeyError, ValueError, TypeError):
            continue
        stations.append({
            "name": (row.get("stop_name") or "").strip(),
            "lines": " ".join((row.get("daytime_routes") or "").split()),
            "lon": lon,
            "lat": lat,
        })
    stations.sort(key=lambda s: (s["name"], s["lines"]))
    return stations


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="Fetch subway stations to a bundled JSON.")
    ap.add_argument("--output", "-o", default="Resources/subway_stations.json")
    ap.add_argument("--borough", default="M", help="MTA borough code (M=Manhattan)")
    args = ap.parse_args(argv)

    stations = fetch(args.borough)
    with open(args.output, "w") as fh:
        json.dump(stations, fh, indent=2)
    print(f"Wrote {len(stations)} subway stations to {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
