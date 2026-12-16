import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

const _repo = 'Daniel19Arias/sondea';

class UpdateInfo {
  UpdateInfo(this.build, this.url);
  final int build;
  final String url;
}

/// Mira la última release de GitHub (tag `build-N`) y la compara con el
/// número de compilación instalado. Devuelve null si no hay nada nuevo o no hay red.
Future<UpdateInfo?> checkForUpdate() async {
  try {
    final res = await http
        .get(
          Uri.parse('https://api.github.com/repos/$_repo/releases/latest'),
          headers: {'Accept': 'application/vnd.github+json'},
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return null;
    final j = jsonDecode(res.body) as Map<String, dynamic>;
    final latest = int.tryParse((j['tag_name'] as String).replaceFirst('build-', ''));
    if (latest == null) return null;
    final current = int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;
    if (latest <= current) return null;
    for (final a in (j['assets'] as List<dynamic>)) {
      final name = a['name'] as String;
      if (name.endsWith('.apk')) {
        return UpdateInfo(latest, a['browser_download_url'] as String);
      }
    }
  } catch (_) {
    // Sin red o límite de la API: se intentará la próxima vez que se abra.
  }
  return null;
}

/// Comprueba y, si hay versión nueva, la descarga e inicia la instalación.
/// Android pedirá confirmar la instalación (no se puede evitar).
Future<void> checkAndUpdate(BuildContext context, {bool manual = false}) async {
  final u = await checkForUpdate();
  if (!context.mounted) return;
  if (u == null) {
    if (manual) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Ya tienes la última versión')));
    }
    return;
  }
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(info: u),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.info});
  final UpdateInfo info;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  double? _progress;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    try {
      OtaUpdate()
          .execute(widget.info.url, destinationFilename: 'sondea-update.apk')
          .listen(
        (event) {
          final s = event.status.name;
          if (s == 'DOWNLOADING') {
            final pct = double.tryParse(event.value ?? '');
            if (pct != null && mounted) setState(() => _progress = pct / 100);
          } else if (s == 'INSTALLING' || s == 'INSTALLATION_DONE') {
            if (mounted) Navigator.of(context).pop();
          } else if (s.contains('ERROR') || s == 'CANCELED') {
            if (mounted) {
              setState(() => _error = s == 'PERMISSION_NOT_GRANTED_ERROR'
                  ? 'Permite a Sondea instalar apps en Ajustes y vuelve a abrirla.'
                  : 'No se pudo actualizar ($s).');
            }
          }
        },
        onError: (_) {
          if (mounted) setState(() => _error = 'No se pudo actualizar.');
        },
      );
    } catch (_) {
      setState(() => _error = 'No se pudo actualizar.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Actualizando Sondea'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_error != null)
            Text(_error!)
          else ...[
            const Text('Descargando la versión nueva…'),
            const SizedBox(height: 16),
            LinearProgressIndicator(value: _progress),
          ],
        ],
      ),
      actions: [
        if (_error != null)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cerrar'),
          ),
      ],
    );
  }
}
