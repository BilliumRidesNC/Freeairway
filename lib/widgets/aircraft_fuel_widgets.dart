import 'package:flutter/material.dart';
import '../models/aircraft_fuel.dart';
import '../models/planning_numbers.dart';
import '../models/aircraft_registration.dart';
import '../models/aircraft_performance_reference.dart';

/// Creates/edits a pilot-controlled profile, with optional historical references.
class AircraftProfileDialog extends StatefulWidget {
  final AircraftProfile? previous;
  final String newId;
  final List<String> existingNames;
  final RegistrationLookup lookup;
  const AircraftProfileDialog({super.key, this.previous, required this.newId, this.existingNames = const [], this.lookup = lookupRegistry});
  @override
  State<AircraftProfileDialog> createState() => _AircraftProfileDialogState();
}

class _AircraftProfileDialogState extends State<AircraftProfileDialog> {
  final _form = GlobalKey<FormState>();
  final _tail = TextEditingController();
  late AircraftRegistration? _registration = widget.previous?.registration;
  AircraftRegistration? _match;
  String? _lookupMessage;
  bool _looking = false;
  AircraftPerformanceReference? _reference;
  bool _referenceConfirmed = false;
  String? _referenceMessage;
  bool _copiedReference = false;
  bool _copiedCapacity = false;

  Future<void> _findRegistration() async {
    final tail = normalizeNNumber(_tail.text);
    if (tail == null) {
      setState(() { _match = null; _lookupMessage = 'Enter a valid US N-number, including N.'; });
      return;
    }
    setState(() { _looking = true; _match = null; _lookupMessage = null; });
    try {
      final result = await widget.lookup(tail);
      if (!mounted) return;
      setState(() {
        _match = result?.tail == tail ? result : null;
        _lookupMessage = _match == null ? 'No matching record in this FAA snapshot. Continue manually.' : null;
      });
    } catch (_) {
      if (mounted) setState(() => _lookupMessage = 'Registry pack unavailable. Continue manually.');
    } finally {
      if (mounted) setState(() => _looking = false);
    }
  }

  void _useMatch() {
    final match = _match;
    if (match == null) return;
    setState(() {
      _registration = match;
      _reference = null;
      _referenceConfirmed = false;
      _referenceMessage = null;
      if (_name.text.trim().isEmpty) {
        final label = match.label;
        _name.text = label.length <= 80 ? label : match.tail;
      }
      _match = null;
      _lookupMessage = null;
    });
  }

  Widget _registrationSection() => Column(
    crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (_registration != null) ...[
        Text(_registration!.label, style: const TextStyle(fontWeight: FontWeight.bold)),
        Text(_registration!.details, style: const TextStyle(fontSize: 12)),
        const Text('Saved FAA snapshot, not current configuration or airworthiness. Verify the aircraft and applicable POH.',
          style: TextStyle(fontSize: 11, color: Colors.amberAccent)),
        TextButton(onPressed: () => setState(() {
          if (_copiedReference) {
            _tas.clear(); _rate.clear(); _source.clear();
            if (_copiedCapacity) _capacity.clear();
            _copiedReference = false; _copiedCapacity = false;
          }
          if (_name.text == _registration!.label || _name.text == _registration!.tail) _name.clear();
          _registration = null; _match = null; _lookupMessage = null;
          _reference = null; _referenceConfirmed = false; _referenceMessage = null;
        }), child: Text(_copiedReference ? 'Remove link and copied values' : 'Remove registry link')),
      ] else if (widget.previous == null) ...[
        TextField(controller: _tail, enabled: !_looking,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'US N-number (optional)', hintText: 'Include N',
            border: OutlineInputBorder()),
          onChanged: (_) => setState(() { _match = null; _lookupMessage = null; })),
        const SizedBox(height: 6),
        OutlinedButton.icon(onPressed: _looking ? null : _findRegistration,
          icon: const Icon(Icons.search), label: Text(_looking ? 'Looking up…' : 'Look up aircraft')),
        if (_lookupMessage != null) Text(_lookupMessage!, style: const TextStyle(fontSize: 12)),
        if (_match != null) ...[
          Text(_match!.label, style: const TextStyle(fontWeight: FontWeight.bold)),
          Text(_match!.details, style: const TextStyle(fontSize: 12)),
          const Text('Verify the aircraft identity and installed equipment independently. Registry identity alone does not supply performance values.',
            style: TextStyle(fontSize: 11, color: Colors.amberAccent)),
          FilledButton.tonal(onPressed: _useMatch, child: const Text('Use aircraft identity')),
        ],
      ],
      const SizedBox(height: 10),
    ],
  );
  void _applyReference() {
    final reference = _reference;
    if (!_referenceConfirmed || reference == null || _registration == null ||
        !reference.matches(_registration!)) return;
    if ([_tas, _rate, _source].any((c) => c.text.trim().isNotEmpty)) {
      setState(() => _referenceMessage =
          'Existing cruise values or source notes were preserved. To use this reference, clear those three fields first.');
      return;
    }
    setState(() {
      _tas.text = reference.ktas.toString();
      _rate.text = reference.gph.toString();
      if (_capacity.text.trim().isEmpty && reference.usableGal != null) {
        _capacity.text = reference.usableGal.toString();
        _copiedCapacity = true;
      }
      _source.text = reference.sourceNote;
      _copiedReference = true;
      _referenceMessage = 'Reference copied to blank fields. Review the values below; other fields remain yours to complete.';
      _referenceConfirmed = false;
    });
  }

  Widget _performanceSection() {
    final registration = _registration;
    if (registration == null || widget.previous != null) return const SizedBox.shrink();
    final references = AircraftPerformanceReference.forRegistration(registration);
    if (references.isEmpty) return const Padding(
      padding: EdgeInsets.only(bottom: 12),
      child: Text('No matching performance reference yet. Enter values from your aircraft-specific AFM/POH.',
        style: TextStyle(fontSize: 12)),
    );
    final selected = _reference;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Performance reference suggestions', style: TextStyle(fontWeight: FontWeight.bold)),
      const Text('Historical published examples, not current aircraft-specific data. Select only after checking your own AFM/POH and supplements.',
        style: TextStyle(fontSize: 12, color: Colors.amberAccent)),
      for (final reference in references)
        OutlinedButton(
          key: ValueKey(reference.id),
          onPressed: () => setState(() {
            _reference = reference;
            _referenceConfirmed = false;
            _referenceMessage = null;
          }),
          child: Text('${selected == reference ? "✓ " : ""}${reference.label}'),
        ),
      if (selected != null) ...[
        Text(selected.conditions, style: const TextStyle(fontSize: 12)),
        Text(selected.usableGal == null
            ? 'Usable capacity: enter from your aircraft documents.'
            : 'Reference usable capacity: ${selected.usableGal} US gal; confirm tank configuration.',
          style: const TextStyle(fontSize: 12)),
        Text(selected.document, style: const TextStyle(fontSize: 12)),
        SelectableText(selected.url, style: const TextStyle(fontSize: 11)),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _referenceConfirmed,
          onChanged: (value) => setState(() => _referenceConfirmed = value ?? false),
          title: const Text('I checked my aircraft’s current AFM/POH, supplements, equipment, fuel configuration and these conditions.',
            style: TextStyle(fontSize: 12)),
          controlAffinity: ListTileControlAffinity.leading,
        ),
        FilledButton.tonal(
          onPressed: _referenceConfirmed ? _applyReference : null,
          child: const Text('Apply reference to blank fields'),
        ),
        if (_referenceMessage != null)
          Text(_referenceMessage!, style: const TextStyle(fontSize: 12)),
      ],
      const SizedBox(height: 12),
    ]);
  }

  late final _name = TextEditingController(text: widget.previous?.name ?? '');
  late final _source = TextEditingController(text: widget.previous?.source ?? '');
  late final _tas = TextEditingController(text: widget.previous?.ktas.toString() ?? '');
  late final _rate = TextEditingController(text: widget.previous?.gph.toString() ?? '');
  late final _capacity = TextEditingController(text: widget.previous?.usableGal.toString() ?? '');
  late final _taxi = TextEditingController(text: widget.previous?.taxiGal.toString() ?? '');
  late final _climb = TextEditingController(text: widget.previous?.extraClimbGal.toString() ?? '');
  late final _other = TextEditingController(text: widget.previous?.otherGal.toString() ?? '');
  late final _reserve = TextEditingController(text: widget.previous?.reserveMinutes.toString() ?? '');

  @override
  void dispose() {
    for (final c in [_tail,_name,_source,_tas,_rate,_capacity,_taxi,_climb,_other,_reserve]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _number(TextEditingController controller, String label, {bool allowZero = false, bool Function(double?)? supported, String? range}) =>
    Padding(padding: const EdgeInsets.only(bottom: 10), child: TextFormField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      validator: (raw) {
        final value = parseFuelNumber(raw ?? '');
        if (value == null || (!allowZero && value == 0)) {
          return allowZero ? 'Enter a number ≥ 0 (explicit zero allowed)' : 'Enter a positive number';
        }
        if (supported != null && !supported(value)) return range;
        return null;
      },
    ));

  void _save() {
    if (!_form.currentState!.validate()) return;
    final p = AircraftProfile(
      id: widget.previous?.id ?? widget.newId,
      name: _name.text.trim(), source: _source.text.trim(), registration: _registration,
      ktas: parseFuelNumber(_tas.text)!, gph: parseFuelNumber(_rate.text)!,
      usableGal: parseFuelNumber(_capacity.text)!, taxiGal: parseFuelNumber(_taxi.text)!,
      extraClimbGal: parseFuelNumber(_climb.text)!, otherGal: parseFuelNumber(_other.text)!,
      reserveMinutes: parseFuelNumber(_reserve.text)!,
    );
    if (p.valid) Navigator.of(context).pop(p);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.previous == null ? 'New aircraft profile' : 'Edit aircraft profile'),
    content: SizedBox(width: 390, child: Form(key: _form, child: SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Ground test • Use aircraft-specific AFM/POH data. All fuel volumes are US gallons.',
          style: TextStyle(color: Colors.amberAccent, fontSize: 12)),
        const SizedBox(height: 12),
        _registrationSection(),
        _performanceSection(),
        TextFormField(controller: _name, maxLength: 80,
          decoration: const InputDecoration(labelText: 'Aircraft name', border: OutlineInputBorder()),
          validator: (value) {
            if (value == null || value.trim().isEmpty || value.trim().length > 80) return 'Enter an aircraft name';
            if (widget.existingNames.any((name) => name.toLowerCase() == value.trim().toLowerCase())) return 'Choose a unique aircraft name';
            return null;
          }),
        TextFormField(controller: _source, maxLength: 160,
          decoration: const InputDecoration(labelText: 'Source / notes (optional)', border: OutlineInputBorder())),
        _number(_tas, 'Cruise KTAS', supported: validCruiseTas, range: 'Enter 0.01–2000 KTAS'),
        _number(_rate, 'Cruise US gal/hr', supported: validCruiseRate, range: 'Enter 0.01–10000 GPH'),
        _number(_capacity, 'Usable capacity (US gal)'),
        _number(_taxi, 'Taxi / startup (US gal)', allowZero: true),
        _number(_climb, 'Extra climb (US gal)', allowZero: true),
        _number(_other, 'Other fuel (US gal)', allowZero: true),
        _number(_reserve, 'Reserve (minutes)'),
        const Text('Extra climb is added to full-route cruise fuel. Enter explicit zero only where intended. '
          'Reserve is your stated target, not a regulatory minimum. Saving applies the cruise defaults to the current route.',
          style: TextStyle(fontSize: 11, color: Colors.white70)),
      ]),
    ))),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      FilledButton(onPressed: _save, child: const Text('Save & use')),
    ],
  );
}

/// Fuel display does not claim that a margin meets regulatory requirements.
class FuelPlanSummary extends StatelessWidget {
  final FuelPlan plan;
  final double reserveMinutes;
  const FuelPlanSummary({super.key, required this.plan, required this.reserveMinutes});

  String _endurance(double hours) => hours > 0 && hours < .01
      ? '<0.01 h' : '${hours.toStringAsFixed(2)} h';
  String _gal(double number) => number > 0 && number < 0.01
      ? '<0.01 gal' : '${number.toStringAsFixed(2)} gal';
  Widget _line(String label, double value, {bool strong = false, Color? color}) =>
    Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label, style: TextStyle(fontSize: 12,
          fontWeight: strong ? FontWeight.bold : FontWeight.normal))),
        Text(_gal(value), style: TextStyle(fontSize: 13, color: color,
          fontWeight: strong ? FontWeight.bold : FontWeight.normal)),
      ],
    ));

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    _line('Full-route cruise estimate', plan.cruiseGal),
    _line('Startup / taxi allowance', plan.taxiGal),
    _line('Extra climb allowance', plan.extraClimbGal),
    _line('Other / contingency allowance', plan.otherGal),
    _line('Estimated burn + allowances', plan.expectedBurnGal, strong: true),
    _line('Chosen reserve (${reserveMinutes.toString()} min)', plan.reserveGal),
    const Divider(),
    _line('Estimated total incl. chosen reserve', plan.requiredGal,
      strong: true, color: Colors.cyanAccent),
    _line('Profile usable capacity', plan.usableCapacityGal),
    if (plan.exceedsCapacity)
      const Text('Estimated total exceeds profile usable capacity.',
        style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold)),
    if (plan.departureGal != null) ...[
      const Divider(),
      _line('Entered usable fuel before taxi', plan.departureGal!),
      if (plan.estimatedRemainingGal! < 0)
        _line('Estimated burn shortfall', -plan.estimatedRemainingGal!, strong: true, color: Colors.amberAccent)
      else
        _line('Estimated arrival fuel', plan.estimatedRemainingGal!),
      _line(plan.shortfall ? 'Shortfall vs chosen reserve' : 'Margin vs chosen reserve',
        plan.reserveMarginGal!.abs(), strong: true,
        color: plan.shortfall ? Colors.amberAccent : Colors.white),
      if (plan.cruiseEnduranceHours != null)
        Text('Cruise-equivalent endurance incl. reserve: ${_endurance(plan.cruiseEnduranceHours!)}',
          style: const TextStyle(fontSize: 12)),
      const Text('Positive margin is arithmetic only, not confirmation of safe or legal flight.',
        style: TextStyle(fontSize: 11, color: Colors.amberAccent)),
    ],
  ]);
}
