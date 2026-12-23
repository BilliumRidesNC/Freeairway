import 'aircraft_registration.dart';

/// Historical reference points, not performance approval or a flight calculator.
/// Only exact registry candidates are offered. The pilot must independently
/// confirm the applicable current AFM/POH, supplements and configuration.
class AircraftPerformanceReference {
  final String id, model, modelCode, engine, serialPrefix;
  final int firstYear, lastYear, firstSerial;
  final String setting, conditions, document, url;
  final int ktas;
  final double gph;
  final int? usableGal;

  const AircraftPerformanceReference({
    required this.id, required this.model, required this.modelCode,
    required this.engine, required this.serialPrefix,
    required this.firstYear, required this.lastYear, required this.firstSerial,
    required this.setting, required this.conditions, required this.document,
    required this.url, required this.ktas, required this.gph, this.usableGal,
  });

  bool matches(AircraftRegistration r) {
    final year = int.tryParse(r.year);
    final serial = r.serial.trim().toUpperCase();
    if (r.manufacturer.trim().toUpperCase() != 'CESSNA' ||
        r.model.trim().toUpperCase() != model || r.modelCode != modelCode ||
        r.engineManufacturer.trim().toUpperCase() != 'LYCOMING' ||
        r.engineModel.trim().toUpperCase() != engine ||
        year == null || year < firstYear || year > lastYear ||
        !serial.startsWith(serialPrefix)) return false;
    final suffix = serial.substring(serialPrefix.length);
    if (!RegExp(r'^\d{4}$').hasMatch(suffix)) return false;
    return int.parse(suffix) >= firstSerial;
  }

  String get label => '$setting • $ktas KTAS / $gph GPH';
  String get sourceNote => 'Ref: $document; $setting; $conditions';

  static List<AircraftPerformanceReference> forRegistration(
      AircraftRegistration registration) =>
      catalog.where((reference) => reference.matches(registration)).toList();

  static const catalog = [
    AircraftPerformanceReference(
      id: '172s-1998-r5-6000-2500', model: '172S', modelCode: '2072439',
      engine: 'IO-360-L2A', serialPrefix: '172S',
      firstYear: 1998, lastYear: 2004, firstSerial: 8001,
      setting: '65% / 2500 RPM', conditions: '6000 ft pressure alt, ISA, 2550 lb, recommended lean, speed fairings',
      document: 'C172S info manual Rev 5 (2004), p5-19',
      url: 'https://flykentucky.com/wp-content/uploads/2023/10/Cessna-172S-POH.pdf',
      ktas: 114, gph: 9.0, usableGal: 53,
    ),
    AircraftPerformanceReference(
      id: '172s-1998-r5-6000-2400', model: '172S', modelCode: '2072439',
      engine: 'IO-360-L2A', serialPrefix: '172S',
      firstYear: 1998, lastYear: 2004, firstSerial: 8001,
      setting: '57% / 2400 RPM', conditions: '6000 ft pressure alt, ISA, 2550 lb, recommended lean, speed fairings',
      document: 'C172S info manual Rev 5 (2004), p5-19',
      url: 'https://flykentucky.com/wp-content/uploads/2023/10/Cessna-172S-POH.pdf',
      ktas: 108, gph: 8.2, usableGal: 53,
    ),
    AircraftPerformanceReference(
      id: 't182t-2001-r2-10000-24', model: 'T182T', modelCode: '2072738',
      engine: 'TIO-540-AK1A', serialPrefix: 'T1820',
      firstYear: 2001, lastYear: 2001, firstSerial: 8001,
      setting: '75% / 2400 RPM / 24 inHg', conditions: '10000 ft pressure alt, ISA, 3100 lb, rec lean, cowl flaps closed, speed fairings',
      document: 'T182T POH Rev 2 (2001), p5-26',
      url: 'https://americanflightschools.com/wp-content/uploads/2020/10/Cessna-182T-POH.pdf',
      ktas: 145, gph: 14.5,
    ),
    AircraftPerformanceReference(
      id: 't182t-2001-r2-10000-22', model: 'T182T', modelCode: '2072738',
      engine: 'TIO-540-AK1A', serialPrefix: 'T1820',
      firstYear: 2001, lastYear: 2001, firstSerial: 8001,
      setting: '68% / 2400 RPM / 22 inHg', conditions: '10000 ft pressure alt, ISA, 3100 lb, rec lean, cowl flaps closed, speed fairings',
      document: 'T182T POH Rev 2 (2001), p5-26',
      url: 'https://americanflightschools.com/wp-content/uploads/2020/10/Cessna-182T-POH.pdf',
      ktas: 139, gph: 13.0,
    ),
  ];
}
