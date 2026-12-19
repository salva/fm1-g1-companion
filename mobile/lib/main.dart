import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'abi.dart';
import 'library.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    runApp(Companion(await Library.open()));
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Text(
              'No se pudo abrir la biblioteca. Comprueba el almacenamiento y la instalación de la ABI FM-1 v1.',
            ),
          ),
        ),
      ),
    );
  }
}

class Companion extends StatefulWidget {
  final Library library;
  const Companion(this.library, {super.key});
  @override
  State<Companion> createState() => _CompanionState();
}

class _CompanionState extends State<Companion> with WidgetsBindingObserver {
  int page = 0;
  bool busy = false, loading = false;
  String message = '', filter = '';
  List<File> files = [];
  File? current;
  Song? song;
  Library get library => widget.library;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    task(refresh);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    library.abi.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && loading) library.abi.cancel();
  }

  Future<void> refresh() async {
    files = await library.entries();
  }

  Future<void> task(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await action();
    } on AbiError catch (e) {
      message = '$e Comprueba el original y vuelve a abrirlo.';
    } catch (_) {
      message = 'No se pudo completar la operación. Comprueba espacio y permisos. Revisa el destino antes de reintentar.';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          loading = false;
        });
      }
    }
  }

  void open([File? existing]) => task(() async {
    final file = existing ?? await library.pick();
    if (file == null || !mounted) return;
    if (existing == null) await refresh();
    if (!mounted) return;
    setState(() {
      loading = true;
      message = 'Validando copia privada…';
    });
    final result = await library.abi.load(file.path);
    current = file;
    song = result;
    message = '';
    page = 2;
  });

  void save(bool midi) => task(() async {
    final saved = await library.export(song!, midi);
    message = saved
        ? 'Entregado al selector. Destino sin verificar.'
        : 'Exportación cancelada. Se conserva la copia privada.';
  });

  String name(File f) => f.path.split('/').last;
  String take(File f) => f.parent.path.split('-').last;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff00695c),
      scaffoldBackgroundColor: const Color(0xffeff1ed),
    ),
    home: Scaffold(
      bottomNavigationBar: NavigationBar(
        selectedIndex: page,
        onDestinationSelected: (i) => setState(() => page = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.library_music),
            label: 'Biblioteca',
          ),
          NavigationDestination(icon: Icon(Icons.usb), label: 'Dispositivo'),
          NavigationDestination(icon: Icon(Icons.headphones), label: 'Escucha'),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'FM-1 · Prototipo local',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            if (busy) const LinearProgressIndicator(),
            if (message.isNotEmpty)
              Semantics(liveRegion: true, child: Text(message)),
            if (loading)
              OutlinedButton(
                onPressed: () => library.abi.cancel(),
                child: const Text('Cancelar validación'),
              ),
            if (page == 0) ...[
              const Text(
                'Proyecto JSON o captura ZIP. BIN se importa sin referencia externa. Máximo 4 MiB. Se guarda una copia privada antes de validar.',
              ),
              FilledButton(
                onPressed: busy ? null : () => open(),
                child: const Text('Importar'),
              ),
              TextFormField(
                initialValue: filter,
                onChanged: (s) => setState(() => filter = s),
                decoration: const InputDecoration(labelText: 'Buscar copias'),
              ),
              for (final f in files.where(
                (f) => name(f).toLowerCase().contains(filter.toLowerCase()),
              ))
                ListTile(
                  title: Text(name(f)),
                  subtitle: Text('Toma ${take(f)} · Abrir y validar'),
                  enabled: !busy,
                  onTap: () => open(f),
                ),
            ] else if (page == 1) ...[
              const Text(
                'USB no disponible en este prototipo. Para consultar una copia existente vuelve a Biblioteca.',
              ),
              const Text(
                'Primera copia: no actualices el firmware ni reinicies el FM-1 antes de preservar el original.',
              ),
            ] else if (song == null) ...[
              const Text(
                'Audio pendiente de validación. Abre una copia para consultar y exportar el arreglo.',
              ),
              TextButton(
                onPressed: () => setState(() => page = 0),
                child: const Text('Ir a Biblioteca'),
              ),
            ] else
              ...details(song!.info),
          ],
        ),
      ),
    ),
  );

  List<Widget> details(Map<String, dynamic> info) {
    final data = info['song'];
    final parts = data['SONG']['capas_por_parte'] as List;
    return [
      Text('${name(current!)} · ${take(current!)}'),
      Text(switch (info['origin']) {
        'project' => 'Proyecto H1 validado',
        'image_checked' => 'Imagen con integridad comprobada',
        _ => 'Imagen sin referencia',
      }),
      Text(
        '${data['modo']} · ${data['bpm']} BPM · ${data['compas']} · ${data['duracion_segundos'].toStringAsFixed(2)} s',
      ),
      const Text('Audio pendiente de validación.'),
      Text(
        data['SONG']['activo'] ? 'SONG activo' : 'Una vuelta · SONG inactivo',
      ),
      for (final (i, ids) in parts.indexed)
        Text('Parte ${i + 1} · Capas: ${ids.isEmpty ? "—" : ids.join(", ")}'),
      for (final layer in data['capas'])
        Text(
          'Capa ${layer['capa']} · ${layer['instrumento'] ?? "Desconocido"} · ${layer['notas']} notas',
        ),
      Text(
        'MIDI tipo 1 · 96 PPQ · ${info['tracks']} pistas · ${info['attacks']} ataques. Sin timbres ni efectos H1. Puede redondear tiempos y repetir canales tras 15 pistas musicales.',
      ),
      FilledButton(
        onPressed: busy ? null : () => save(true),
        child: const Text('Exportar MIDI'),
      ),
      const Text(
        'El proyecto incluye componentes y ajustes H1. No incluye la imagen de flash.',
      ),
      OutlinedButton(
        onPressed: busy ? null : () => save(false),
        child: const Text('Exportar JSON'),
      ),
    ];
  }
}
