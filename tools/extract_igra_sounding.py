#!/usr/bin/env python3
"""Extract one sounding from an IGRA v2 station archive as a CSV.

Usage:
    python3 -I tools/extract_igra_sounding.py USM00074794-data.txt.zip 1969 7 16 14 \
        tools/data/igra2_usm00074794_1969071614.csv

Input is NOAA NCEI's Integrated Global Radiosonde Archive, version 2 (Durre,
Yin, Vose, Applequist and Arnfield 2018; public domain, a US Government work),
a station's period-of-record file, as published at
https://www.ncei.noaa.gov/data/integrated-global-radiosonde-archive/access/data-por/
The repository's sounding was extracted from USM00074794-data.txt.zip (Cape
Kennedy, 28.4667 N, 80.55 W, 3 m), Last-Modified 17 Nov 2026 22:48:15 GMT,
52,532,174 bytes, sha256
376664fce540f4420655df141f664da64f0386f1ae5fc044ccf2b1fcd8251dff.

The station has four soundings on 16 July 1969, at 00, 06, 14 and 20 UTC
(release times not recorded); the 14 UTC one is the nearest to Apollo 11's
launch at 13:32 UTC. It holds the mandatory levels only.

The record format is IGRA v2's "igra2-data-format.txt": a header line
starting with '#' (ID in columns 2-12, year 14-17, month 19-20, day 22-23,
hour 25-26, release time 28-31, levels 33-36), then one line per level:
level types 1-2, elapsed time 4-8, pressure 10-15 (Pa) and its flag 16,
geopotential height 17-21 (m) and its flag 22, temperature 23-27 (tenths of
a degree C) and its flag 28, relative humidity 29-33 (tenths of a per cent),
dew-point depression 35-39 (tenths of a degree C), wind direction 41-45
(degrees) and speed 47-51 (tenths of m/s); -9999 (-8888 for removed values)
is missing. The flags: A the value passed the tier-1 checks, B it passed the
tier-1 and tier-2 checks.

Output: the values in SI units with a header naming the source; missing
values are empty fields.
"""
import csv
import sys
import zipfile


def number(text):
    text = text.strip()
    if text in ("", "-9999", "-8888"):
        return None
    return int(text)


def soundings(path):
    """Each sounding in the archive: its header fields and level lines."""
    with zipfile.ZipFile(path) as z:
        (name,) = z.namelist()
        with z.open(name) as f:
            header, levels = None, []
            for raw in f:
                line = raw.decode("ascii").rstrip("\r\n")
                if line.startswith("#"):
                    if header:
                        yield header, levels
                    header = {
                        "id": line[1:12], "year": int(line[13:17]), "month": int(line[18:20]),
                        "day": int(line[21:23]), "hour": int(line[24:26]), "release": line[27:31].strip(),
                        "levels": int(line[32:36]),
                    }
                    levels = []
                else:
                    levels.append(line)
            if header:
                yield header, levels


def level(line):
    pressure = number(line[9:15])
    height = number(line[16:21])
    temperature = number(line[22:27])
    humidity = number(line[28:33])
    depression = number(line[34:39])
    direction = number(line[40:45])
    speed = number(line[46:51])
    return {
        "type": line[0:2],
        "pressure_pa": pressure,
        "pressure_flag": line[15].strip(),
        "height_m": height,
        "height_flag": line[21].strip(),
        "temperature_c": None if temperature is None else temperature / 10,
        "temperature_flag": line[27].strip(),
        "relative_humidity_pct": None if humidity is None else humidity / 10,
        "dewpoint_depression_c": None if depression is None else depression / 10,
        "wind_direction_deg": direction,
        "wind_speed_ms": None if speed is None else speed / 10,
    }


def main():
    if len(sys.argv) != 7:
        sys.exit(__doc__)
    path, year, month, day, hour, out = sys.argv[1], *map(int, sys.argv[2:6]), sys.argv[6]
    for header, lines in soundings(path):
        if (header["year"], header["month"], header["day"], header["hour"]) == (year, month, day, hour):
            break
    else:
        sys.exit(f"no sounding at {year}-{month:02}-{day:02} {hour:02} UTC in {path}")
    assert len(lines) == header["levels"], (len(lines), header["levels"])
    rows = [level(line) for line in lines]
    # Level type 1x is a standard (mandatory) pressure level, 2x another
    # pressure level, 3x a non-pressure level; x1 the surface.
    mandatory = all(r["type"][0] == "1" or r["type"][1] == "1" for r in rows)
    missing = [f"{r['pressure_pa'] / 100:g} hPa" for r in rows
               if r["type"][1] != "1" and r["relative_humidity_pct"] is None]
    with open(out, "w", newline="") as f:
        f.write(f"# IGRA v2 (NOAA NCEI, public domain), station {header['id']}, "
                f"{year}-{month:02}-{day:02} {hour:02} UTC (release time {header['release']}), "
                f"{header['levels']} levels; tools/extract_igra_sounding.py\n")
        f.write(f"# {'mandatory levels only' if mandatory else 'mandatory and significant levels'}; "
                f"relative humidity missing at {', '.join(missing) if missing else 'none'}\n")
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()), lineterminator="\n")
        w.writeheader()
        for r in rows:
            w.writerow({k: ("" if v is None else v) for k, v in r.items()})


if __name__ == "__main__":
    main()
