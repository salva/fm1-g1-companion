import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'device_link.dart';

class DeviceView extends StatefulWidget {
  const DeviceView({
    super.key,
    required this.root,
    required this.captured,
    required this.onBusy,
  });
  final Directory root;
  final void Function(File file, bool withProject) captured;
  final void Function(bool busy) onBusy;
  @override
  State<DeviceView> createState() => _DeviceViewState();
}

class _DeviceViewState extends State<DeviceView> with WidgetsBindingObserver {
  final _ports = <Pair, String>{};
  Pair? _pair;
  DeviceLink? _link;
  Map? _info;
  String _message = '', _stage = '';
  String? _lastHash;
  int? _bytes, _free;
  int _epoch = 0;
  bool _active = true;
  bool get _busy => _link != null;
  File get _marker => File('${widget.root.path}/.g1-session');

  Future<String?> _interrupted() async {
    final marker = _marker;
    if (!await marker.exists()) return null;
    final fields = (await marker.readAsString()).split(':');
    final owner = int.tryParse(fields.first);
    if (owner != null && owner != pid) {
      // Single application process; never touch this process's staging area.
      final pattern = RegExp('^\\.g1-$owner-[a-zA-Z0-9]{6}\$');
      await for (final entity in marker.parent.list(followLinks: false)) {
        if (entity is! Directory ||
            !pattern.hasMatch(entity.path.split('/').last)) {
          continue;
        }
        try {
          final zip = File('${entity.path}/captura.zip');
          if (await FileSystemEntity.type(zip.path, followLinks: false) ==
              FileSystemEntityType.file) {
            await zip.delete();
          }
          await entity.delete();
        } on FileSystemException {
          // Other files are never recursively removed.
        }
      }
    }
    return fields.last == 'copy' ? 'Copia' : 'Identificación';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isAndroid) _list();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _link?.cancelled = true;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    _active = state == AppLifecycleState.resumed;
    if (!_active) {
      _epoch++;
      _link?.cancelled = true;
      setState(() {
        _pair = null;
        _info = null;
        _ports.clear();
      });
    } else if (!_busy && Platform.isAndroid) {
      _list();
    }
  }

  Future<void> _list() async {
    final epoch = ++_epoch;
    setState(() {
      _pair = null;
      _info = null;
      _ports.clear();
      _message = 'Buscando puertos…';
    });
    try {
      final result = (await midiChannel.invokeMapMethod<String, dynamic>(
        'list',
      ))!;
      final interrupted = g1Lab ? await _interrupted() : null;
      if (!mounted || epoch != _epoch) return;
      _free = result['free'];
      var incomplete = false;
      for (final d in result['devices']) {
        if (d['inputs'] == 0 || d['outputs'] == 0) incomplete = true;
        for (var i = 0; i < d['inputs']; i++) {
          for (var o = 0; o < d['outputs']; o++) {
            _ports[(id: d['id'] as int, input: i, output: o)] =
                '${d['name'] ?? 'USB MIDI'} · ID ${d['id']}\nEntrada $i · salida $o';
          }
        }
      }
      setState(() {
        _message = [
          if (interrupted != null)
            '$interrupted interrumpida. Revisa las copias en Biblioteca y vuelve a elegir el par.',
          if (_ports.isEmpty) 'Sin pares USB-MIDI disponibles. Comprueba el cable de datos, el adaptador USB host y la alimentación.',
          if (incomplete) 'Hay puertos sin pareja en el mismo dispositivo.',
          if (_ports.isNotEmpty)
            'Elige un par. Si hay dudas, conecta sólo un FM‑1.',
          if (g1Lab && result['wait'] > 0)
            'Espera unos segundos antes de consultar.',
        ].join('\n');
      });
    } catch (_) {
      if (mounted && epoch == _epoch) {
        setState(
          () => _message =
              'MIDI del sistema no disponible. Revisa la conexión y repite.',
        );
      }
    }
  }

  Future<void> _start({bool? project}) async {
    if (!g1Lab || _busy || !_active || _pair == null) return;
    final link = DeviceLink(_pair!);
    final epoch = ++_epoch;
    final marker = _marker;
    final root = widget.root;
    File? saved;
    setState(() {
      _link = link;
      _bytes = null;
      _stage = 'Consultando identidad…';
      _message = '';
    });
    widget.onBusy(true);
    try {
      await marker.writeAsString(
        '$pid:${project == null ? 'identify' : 'copy'}',
        flush: true,
      );
      if (link.cancelled) return;
      final result = await link.run(project == null ? null : root, (stage, n) {
        if (mounted) {
          setState(() {
            _stage = stage;
            _bytes = n;
          });
        }
      });
      if (result['take'] != null) {
        saved = File('${root.path}/${result['take']}/captura.zip');
        final hash = result['sha256'];
        _message = 'ZIP verificado en Biblioteca.';
        if (_lastHash != null) {
          _message += hash == _lastHash
              ? ' Imagen igual a la anterior.'
              : ' Atención: la imagen difiere de la anterior.';
        }
        _lastHash = hash;
      } else if (result['info'] != null && !link.cancelled && epoch == _epoch) {
        _info = result['info'];
        _message = 'Consulta terminada.';
      } else {
        _message = link.cancelled
            ? 'Cancelado. Vuelve a elegir el par.'
            : '${result['error']} Vuelve a elegir el par.';
        _pair = null;
        _info = null;
      }
    } catch (_) {
      _pair = null;
      _info = null;
      _message =
          '$_stage Puerto ocupado, permiso denegado o conexión perdida. Revisa Biblioteca, libera el puerto y actualiza.';
    } finally {
      try {
        await marker.delete();
      } on FileSystemException {
        /* Recovery hint only. */
      }
      if (mounted) {
        setState(() {
          _link = null;
          _bytes = null;
        });
        widget.onBusy(false);
        if (saved != null) {
          widget.captured(saved, project == true && _active && epoch == _epoch);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final compatible =
        info?['firmware'] == 'G1' &&
        info?['flash_read'] == true &&
        info?['protocol'] == 1 &&
        info?['size'] == 1048576 &&
        info?['page_size'] == 256;
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (popped, _) async {
        final link = _link;
        if (popped || link == null || link.cancelled || link.publishing) return;
        final cancel = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Lectura en curso'),
            content: const Text(
              'Espera al cierre o cancela para liberar el FM‑1 antes de salir.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Esperar'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Cancelar'),
              ),
            ],
          ),
        );
        if (mounted && _link == link && cancel == true && !link.publishing) {
          setState(() => link.cancelled = true);
        }
      },
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: const Color(0xff202825),
            ),
            child: Text(
              'FM‑1 → teléfono\n${g1Lab && Platform.isAndroid ? 'Ensayo G1 · sólo lectura' : 'USB-MIDI · sin transmisión'}',
              style: const TextStyle(color: Color(0xffeff1ed), fontSize: 18),
            ),
          ),
          const SizedBox(height: 24),
          if (!Platform.isAndroid)
            const Text(
              'USB no disponible en esta plataforma. Importa una copia desde Biblioteca.',
            )
          else if (_busy) ...[
            Semantics(liveRegion: true, child: Text(_stage)),
            if (_bytes != null) ...[
              LinearProgressIndicator(value: _bytes! / 1048576),
              Text('$_bytes / 1048576 bytes'),
            ],
            if (!_link!.publishing)
              OutlinedButton(
                onPressed: _link!.cancelled
                    ? null
                    : () => setState(() => _link!.cancelled = true),
                child: Text(_link!.cancelled ? 'Cancelando…' : 'Cancelar'),
              ),
            const Text(
              'Puedes esperar en otra pestaña. Mantén la app en primer plano.',
            ),
          ] else ...[
            if (!g1Lab)
              const Text(
                'Sólo enumeración. La lectura queda pendiente de ensayos en placa.',
              ),
            Semantics(liveRegion: true, child: Text(_message)),
            for (final port in _ports.entries)
              ListTile(
                title: Text(port.value),
                selected: _pair == port.key,
                trailing: _pair == port.key ? const Icon(Icons.check) : null,
                onTap: () => setState(() {
                  _pair = port.key;
                  _info = null;
                }),
              ),
            OutlinedButton(
              onPressed: _list,
              child: const Text('Actualizar puertos'),
            ),
            if (g1Lab && _pair != null) ...[
              if (info == null)
                FilledButton(
                  onPressed: () => _start(),
                  child: const Text('Consultar identidad'),
                ),
              if (info != null) ...[
                Text(
                  'FM‑1 · ${info['firmware']} ${info['version'] ?? 'versión sin confirmar'}\n'
                  'Perfil ${info['base'] ?? '—'} · mapa ${info['map'] ?? '—'} · protocolo ${info['protocol'] ?? '—'}',
                ),
                if (!compatible)
                  const Text(
                    'Sin lectura G1 compatible. Importa una imagen desde Biblioteca.',
                  )
                else ...[
                  Text(
                    'READ · 1 MiB · páginas de 256 bytes\n${(_free ?? 0) ~/ 1048576} MiB libres. ZIP privado antes del proyecto.',
                  ),
                  if ((_free ?? 0) < 2097152)
                    const Text('Libera al menos 2 MiB para la copia.')
                  else ...[
                    FilledButton(
                      onPressed: () => _start(project: false),
                      child: const Text('Sólo copia'),
                    ),
                    OutlinedButton(
                      onPressed: () => _start(project: true),
                      child: const Text('Copia + proyecto'),
                    ),
                  ],
                ],
              ],
            ],
          ],
          const SizedBox(height: 24),
          Text('Primera copia', style: Theme.of(context).textTheme.titleLarge),
          const Text(
            'Detén la reproducción y espera al autoguardado. Se lee la flash persistida, no los cambios en RAM. Cierra otras apps MIDI. No desconectes durante la lectura.\n\n'
            'Sin G1 compatible, consulta la guía externa de primera copia (UC46). Si dudas del modelo o la alimentación, detente. Un bucle H1 no sustituye la imagen completa.',
          ),
        ],
      ),
    );
  }
}
