import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _version = '1.0.0+1';
const _profile = 'H1 144e131';

void showHelp(BuildContext context, String stage) {
  final diagnostic =
      'FM-1 móvil $_version · ABI 1 · Perfil $_profile\n'
      'Estado: $stage\n'
      'Comprueba permisos, espacio y la copia privada antes de reintentar.';
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Ayuda y avisos',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const CloseButton(),
            ],
          ),
          const Text('Diagnóstico local · revisa antes de copiar'),
          SelectableText(diagnostic),
          OutlinedButton.icon(
            icon: const Icon(Icons.copy),
            label: const Text('Copiar diagnóstico'),
            onPressed: () async {
              var status = 'Diagnóstico copiado.';
              try {
                await Clipboard.setData(ClipboardData(text: diagnostic));
              } catch (_) {
                status = 'No se pudo copiar. Selecciona el texto manualmente.';
              }
              if (context.mounted) {
                Navigator.pop(context);
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(status)));
              }
            },
          ),
          const Text(
            'Biblioteca y recuperación',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const Text(
            'Importa una copia ZIP, un BIN sin referencia o un proyecto JSON. '
            'Se guarda en privado antes de validarse. Una toma puede figurar en la lista aunque sea incompatible. '
            'Al volver se comprueba la huella de la última toma abierta. Si cambió, elige manualmente la copia correcta. '
            'Conserva también tus originales fuera de la aplicación.',
          ),
          const Text(
            'Exportación',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const Text(
            'MIDI contiene el arreglo, no el sonido H1. Usa WAV para guardar la mezcla y JSON para seguir editando. '
            'Guarda aparte una copia privada antes de desinstalar. No compartas la imagen de flash como música. '
            'El selector puede entregar el archivo a otro proveedor. No podemos verificar su recepción. '
            'Si la entrega se interrumpe, revisa el destino antes de repetir.',
          ),
          const Text('Estudio', style: TextStyle(fontWeight: FontWeight.bold)),
          const Text(
            'Elige una parte y una capa. La cinta muestra qué capas pertenecen al arreglo. Solo tiene prioridad sobre SONG y SONG sobre silencio. Cambiar notas modifica todas las vueltas del patrón. El historial conserva las ramas al deshacer y volver a editar.',
          ),
          const Text(
            'Primera copia de H1',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const Text(
            'Decide qué toma persistida conservar. Si hay cambios pendientes en RAM o dudas sobre el acceso, detente. '
            'No fuerces guardado, reinicio ni instalación. Sólo con un procedimiento probado en otro equipo, '
            'realiza fuera de esta app dos lecturas independientes de la flash sin arranque intermedio. '
            'Conserva ambos pares BIN/JSON. Comprueba modelo, tamaño de 1 MiB y SHA-256; '
            'compara los binarios y verifica de nuevo en otro soporte. Ante discrepancias, detente. '
            'Un bucle SYX no sustituye la copia.',
          ),
          const Text('Créditos', style: TextStyle(fontWeight: FontWeight.bold)),
          const Text(
            'Perfil $_profile · Jake Handy. Muestras CC0 de H1: Karoryfer Samples, sfzinstruments, '
            'Versilian Studios, Dr. Narayan Bhagawan Raikar y colaboradores de Discord SFZ GM Bank, '
            'bigcat Instruments e itsclipping.',
          ),
          const ExpansionTile(
            title: Text('Licencia MIT de H1'),
            children: [SelectableText(_license)],
          ),
          TextButton(
            onPressed: () => showLicensePage(
              context: context,
              applicationName: 'FM-1 móvil',
              applicationVersion: _version,
            ),
            child: const Text('Licencias de Flutter y paquetes'),
          ),
        ],
      ),
    ),
  );
}

const _license = '''MIT License

Copyright (c) 2026 Jake Handy

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.''';
