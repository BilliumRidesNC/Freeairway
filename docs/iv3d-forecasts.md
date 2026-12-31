# IV-3D • Terminal forecasts and winds aloft

Internal ground validation. Test data are synthetic. Use the [NWS TAF instruction](https://www.weather.gov/media/directives/010_pdfs/pd01008013curr.pdf), the [AWC Data API](https://aviationweather.gov/data/api/), and the [Open-Meteo pressure level documentation](https://open-meteo.com/en/docs) for reference.

## Terminal forecast checks

- Match the ICAO identifier, UTC issue day and minute, and raw validity group to the structured fields. Allow a UTC offset on the structured time. Accept a 24 end hour as midnight the following day. Test a 30-hour interval crossing year end. Include the start and exclude the end.
- Preserve the complete raw text, including change groups. Check the header and the presence of an initial wind group for active forecasts. The app does not decode forecast weather for a route ETA.
- Use the latest issue. A withdrawal at that time takes priority over active text. Conflicting active rows at that time are ambiguous. Across refreshes, allow an explicit correction or amendment to replace the original at the same time. Reject older data and prevent reactivation of a withdrawn forecast at the same issue time.
- Reject a station-specific inconsistency without discarding valid neighbors. Retain an available prior forecast as cached with its original expiry. An empty successful response clears requested forecasts. A transport failure or unidentifiable response retains marked cache.
- Distinguish NIL, cancellation, future validity, expiry and cache in the display. The five-minute clock tolerance, six-hour update reminder and 30-hour maximum period are application rules. The reminder does not change validity.

## Winds aloft checks

- Request a GFS Global point with UTC hours. Check coordinates, signed longitude wrap, offset, units and time series shape. Reject repeated, reversed, normalized or fractional hours. Include only hours from now through twelve hours ahead. Model run time is unavailable.
- Check 925, 850, 700 and 600 hPa. Divide geopotential meters by 0.3048 for approximate feet MSL and km/h by 1.852 for knots. Keep Celsius and wind-from direction. The synthetic 850 hPa example gives 5,000 ft and 270° true at 20 kt from 1,524 m and 37.04 km/h.
- Omit missing or invalid measurements and levels at or below returned elevation. Drop an hour with inverted heights. This comparison cannot establish terrain clearance along a route.
- Discard pending or displayed results when the waypoint changes. The panel receives coordinates and an identifier. It has no route input reference or write callback. Review the manual wind inputs and both ManualWind.parse call sites in lib/main.dart alongside existing navigation tests.

## Reproduction

Run `flutter test test/iv3d_forecast_test.dart test/shared_weather_page_test.dart test/flight_weather_service_test.dart test/phase210_test.dart` and the verified Android workflow with generated data. Physical comparison to contemporaneous provider reports, network recovery and device behavior remain in IV-3F.
