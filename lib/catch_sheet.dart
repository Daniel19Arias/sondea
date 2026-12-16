import 'package:flutter/material.dart';

import 'db.dart';
import 'geo.dart';
import 'theme.dart';

class CatchSheetResult {
  const CatchSheetResult.save(this.updated) : delete = false;
  const CatchSheetResult.remove()
      : updated = null,
        delete = true;
  final Catch? updated;
  final bool delete;
}

const _speciesBase = ['Black bass', 'Carpa', 'Lucio', 'Barbo'];
const _baitBase = [
  'Vinilo',
  'Cangrejo',
  'Spinnerbait',
  'Crankbait',
  'Jerkbait',
  'Superficie',
];

Future<CatchSheetResult?> showCatchSheet(
  BuildContext context, {
  required Catch fish,
  required String title,
  String? hint,
  bool canDelete = false,
}) {
  return showModalBottomSheet<CatchSheetResult>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _CatchSheet(fish: fish, title: title, hint: hint, canDelete: canDelete),
  );
}

class _CatchSheet extends StatefulWidget {
  const _CatchSheet({
    required this.fish,
    required this.title,
    required this.hint,
    required this.canDelete,
  });
  final Catch fish;
  final String title;
  final String? hint;
  final bool canDelete;

  @override
  State<_CatchSheet> createState() => _CatchSheetState();
}

class _CatchSheetState extends State<_CatchSheet> {
  late String _weight = widget.fish.weightKg == null ? '' : fmtKg(widget.fish.weightKg!);
  late String? _species = widget.fish.species;
  late String? _bait = widget.fish.bait;
  late final _note = TextEditingController(text: widget.fish.note ?? '');

  void _key(String k) {
    setState(() {
      if (k == '⌫') {
        if (_weight.isNotEmpty) _weight = _weight.substring(0, _weight.length - 1);
        return;
      }
      if (k == ',') {
        if (_weight.isEmpty) {
          _weight = '0,';
        } else if (!_weight.contains(',')) {
          _weight += ',';
        }
        return;
      }
      final dot = _weight.indexOf(',');
      if (dot >= 0 && _weight.length - dot > 2) return; // máx. 2 decimales
      if (_weight.length >= 6) return;
      _weight = _weight == '0' ? k : _weight + k;
    });
  }

  Future<String?> _askOther(String title) async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Vale')),
        ],
      ),
    );
    return (v == null || v.isEmpty) ? null : v;
  }

  Widget _chips({
    required List<String> base,
    required String? value,
    required ValueChanged<String?> onChanged,
    required String otherTitle,
    required String otherLabel,
  }) {
    final custom = (value != null && !base.contains(value)) ? value : null;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final o in [...base, if (custom != null) custom])
          ChoiceChip(
            label: Text(o),
            selected: value == o,
            onSelected: (s) => onChanged(s ? o : null),
          ),
        ActionChip(
          label: Text(otherLabel),
          onPressed: () async {
            final v = await _askOther(otherTitle);
            if (v != null) onChanged(v);
          },
        ),
      ],
    );
  }

  void _save() {
    final w = double.tryParse(_weight.replaceAll(',', '.'));
    final note = _note.text.trim();
    final f = widget.fish;
    Navigator.pop(
      context,
      CatchSheetResult.save(Catch(
        id: f.id,
        lat: f.lat,
        lng: f.lng,
        createdAt: f.createdAt,
        species: _species,
        weightKg: w,
        bait: _bait,
        note: note.isEmpty ? null : note,
      )),
    );
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(fontWeight: FontWeight.w700, color: kNavy);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(widget.title,
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.w800, color: kNavy)),
                ),
                if (widget.canDelete)
                  IconButton(
                    tooltip: 'Borrar',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => Navigator.pop(context, const CatchSheetResult.remove()),
                  ),
              ],
            ),
            if (widget.hint != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(widget.hint!, style: TextStyle(color: Colors.grey.shade700)),
              ),
            const Text('Peso', style: label),
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    _weight.isEmpty ? '0' : _weight,
                    style: TextStyle(
                      fontSize: 56,
                      fontWeight: FontWeight.w800,
                      color: _weight.isEmpty ? Colors.grey.shade400 : kBrand,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text('kg', style: TextStyle(fontSize: 20, color: Colors.grey.shade700)),
                ],
              ),
            ),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 2.3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              children: [
                for (final k in ['1', '2', '3', '4', '5', '6', '7', '8', '9', ',', '0', '⌫'])
                  FilledButton.tonal(
                    onPressed: () => _key(k),
                    child: Text(k, style: const TextStyle(fontSize: 22)),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('Especie', style: label),
            _chips(
              base: _speciesBase,
              value: _species,
              onChanged: (v) => setState(() => _species = v),
              otherTitle: 'Especie',
              otherLabel: 'Otro',
            ),
            const SizedBox(height: 12),
            const Text('Cebo', style: label),
            _chips(
              base: _baitBase,
              value: _bait,
              onChanged: (v) => setState(() => _bait = v),
              otherTitle: 'Cebo',
              otherLabel: 'Otro…',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              decoration: const InputDecoration(labelText: 'Nota (opcional)'),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _save,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                child: const Text('Guardar', style: TextStyle(fontSize: 18)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
