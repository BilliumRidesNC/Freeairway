import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

String? normalizeNNumber(String raw) {
  final tail = raw.trim().toUpperCase();
  return RegExp(r'^N[1-9](?:[0-9]{0,4}|[0-9]{0,3}[A-HJ-NP-Z]|[0-9]{0,2}[A-HJ-NP-Z]{2})$')
      .hasMatch(tail) ? tail : null;
}

/// Registry identity only. Never a performance or airworthiness determination.
class AircraftRegistration {
  final String tail, manufacturer, model, serial, year, engineManufacturer,
      engineModel, modelCode, sourceDate;
  const AircraftRegistration({
    required this.tail, required this.manufacturer, required this.model,
    required this.serial, required this.year, required this.engineManufacturer,
    required this.engineModel, required this.modelCode, required this.sourceDate,
  });

  String get label => '$tail • $manufacturer $model';
  String get details => [
    if (year.isNotEmpty) 'Manufactured $year',
    'Serial $serial',
    if (engineModel.isNotEmpty) 'Recorded engine: $engineManufacturer $engineModel',
    'FAA master file date: $sourceDate',
  ].join('\n');

  Map<String, Object> toJson() => {
    'tail': tail, 'manufacturer': manufacturer, 'model': model, 'serial': serial,
    'year': year, 'engineManufacturer': engineManufacturer, 'engineModel': engineModel,
    'modelCode': modelCode, 'sourceDate': sourceDate,
  };

  static AircraftRegistration? fromJson(Object? raw) {
    if (raw is! Map) return null;
    try {
      final r = AircraftRegistration(
        tail: raw['tail'] as String, manufacturer: raw['manufacturer'] as String,
        model: raw['model'] as String, serial: raw['serial'] as String,
        year: raw['year'] as String, engineManufacturer: raw['engineManufacturer'] as String,
        engineModel: raw['engineModel'] as String, modelCode: raw['modelCode'] as String,
        sourceDate: raw['sourceDate'] as String,
      );
      if (normalizeNNumber(r.tail) != r.tail ||
          [r.manufacturer, r.model, r.serial, r.modelCode].any((s) => s.trim().isEmpty) ||
          !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(r.sourceDate) ||
          DateTime.tryParse(r.sourceDate) == null) return null;
      return r;
    } catch (_) { return null; }
  }
}

typedef RegistrationLookup = Future<AircraftRegistration?> Function(String);

/// Null = exact tail absent; errors = data unavailable/corrupt. No fuzzy match.
Future<AircraftRegistration?> lookupRegistry(String input) async {
  final tail = normalizeNNumber(input);
  if (tail == null) throw const FormatException('Invalid N-number');
  final bytes = await rootBundle.load('assets/data/aircraft_registry_${tail[1]}.json.gz');
  return compute(decodeRegistryShard, (tail, bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes)));
}

AircraftRegistration? decodeRegistryShard((String, Uint8List) request) {
  final (tail, bytes) = request;
  final data = jsonDecode(utf8.decode(gzip.decode(bytes)));
  if (data is! Map || data['version'] != 1 || data['records'] is! Map ||
      data['sourceDate'] is! String ||
      !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(data['sourceDate'] as String)) {
    throw const FormatException('Unknown registry format');
  }
  final row = data['records'][tail];
  if (row == null) return null;
  if (row is! List || row.length != 7 || row.any((v) => v is! String)) {
    throw const FormatException('Invalid registry record');
  }
  final result = AircraftRegistration.fromJson({
    'tail': tail, 'manufacturer': row[0], 'model': row[1], 'serial': row[2],
    'year': row[3], 'engineManufacturer': row[4], 'engineModel': row[5],
    'modelCode': row[6], 'sourceDate': data['sourceDate'],
  });
  if (result == null) throw const FormatException('Invalid registry identity');
  return result;
}
