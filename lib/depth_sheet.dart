import 'package:flutter/material.dart';

import 'theme.dart';

/// Pide una profundidad en metros con teclado numérico. Devuelve null si se cierra.
Future<double?> showDepthSheet(BuildContext context, {required String title}) {
  return showModalBottomSheet<double>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _DepthSheet(title: title),
  );
}

class _DepthSheet extends StatefulWidget {
  const _DepthSheet({required this.title});
  final String title;

  @override
  State<_DepthSheet> createState() => _DepthSheetState();
}

class _DepthSheetState extends State<_DepthSheet> {
  String _v = '';

  void _key(String k) {
    setState(() {
      if (k == '⌫') {
        if (_v.isNotEmpty) _v = _v.substring(0, _v.length - 1);
        return;
      }
      if (k == ',') {
        if (_v.isEmpty) {
          _v = '0,';
        } else if (!_v.contains(',')) {
          _v += ',';
        }
        return;
      }
      final dot = _v.indexOf(',');
      if (dot >= 0 && _v.length - dot > 1) return; // 1 decimal
      if (_v.length >= 5) return;
      _v = _v == '0' ? k : _v + k;
    });
  }

  @override
  Widget build(BuildContext context) {
    final value = double.tryParse(_v.replaceAll(',', '.'));
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title,
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w800, color: kNavy)),
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    _v.isEmpty ? '0' : _v,
                    style: TextStyle(
                      fontSize: 56,
                      fontWeight: FontWeight.w800,
                      color: _v.isEmpty ? Colors.grey.shade400 : kBrand,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text('m', style: TextStyle(fontSize: 20, color: Colors.grey.shade700)),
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
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed:
                    (value == null || value <= 0) ? null : () => Navigator.pop(context, value),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                child: const Text('Guardar sonda', style: TextStyle(fontSize: 18)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
