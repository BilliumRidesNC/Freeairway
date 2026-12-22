# FAA NASR database provenance

The regional packages were regenerated using the FAA NASR cycle effective
2026-11-26. All rows in the four CSV input tables had that exact effective date.

Official source: https://www.faa.gov/air_traffic/flight_info/aeronav/aero_data/NASR_Subscription/2026-11-26/

Input ZIPs and SHA-256:

| Source archive | SHA-256 |
|---|---|
| [APT](https://nfdc.faa.gov/webContent/28DaySub/extra/26_Nov_2026_APT_CSV.zip) | eef99c93e896073f2f8634232346de44ff833cc0a5113ca89cae15daab5a854b |
| [FRQ](https://nfdc.faa.gov/webContent/28DaySub/extra/26_Nov_2026_FRQ_CSV.zip) | bb20e1a3a9c22b1afe55e514e730336bdbde7638860486db9924846a276e8ace |
| [NAV](https://nfdc.faa.gov/webContent/28DaySub/extra/26_Nov_2026_NAV_CSV.zip) | 83ea508100751172382104fc589f060512dfe3c72e4a976fdae8d6a39269089d |

Extract APT_BASE.csv, APT_RWY.csv, FRQ.csv and NAV_BASE.csv to one directory.
Run:

    python3 scripts/update_nasr.py --input ./nasr_csv --output ./assets/data --states NC SC VA --cycle 2026-11-26

Runway values are the **longest published physical lengths**, not declared
distances, current availability, suitability, or aircraft performance data.
The join uses SITE_NO plus SITE_TYPE_CODE.

Airport frequencies include only explicitly labeled CTAF and UNICOM
assignments from FRQ.csv, joined on US serviced facility, state and facility
type. Values with multiple frequencies are retained and labeled; missing
values are null. They are not a complete communications listing: tower,
ground, approach, ATIS, frequency remarks and operating hours are not included.
Pilots must consult current FAA charts, Chart Supplement and NOTAMs for
operational use. Landing facility records include non-public facilities and
heliports; inclusion is not an indication of runway suitability or permission.

This PR updates a specific cycle only; automated downloads, expiration
indicators and additional communication services are separate work.
