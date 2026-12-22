import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _version = '1.0.0+1';
const _profile = 'G1W1';

void showHelp(BuildContext context, String stage) {
  final diagnostic =
      'G1 Companion $_version · ABI 1 · Perfil $_profile\n'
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
            'Importa una captura ZIP G1 verificada (mapas 2, 3 o 4) o un proyecto JSON G1W1. '
            'Una copia íntegra puede no contener una canción reproducible. '
            'Al volver se comprueba la huella de la última toma abierta. Si cambió, elige manualmente la copia correcta. '
            'Conserva también tus originales fuera de la aplicación.',
          ),
          const Text(
            'Exportación',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const Text(
            'MIDI contiene el arreglo, no el sonido G1. Usa WAV para guardar la mezcla y JSON para seguir editando. '
            'Guarda aparte una copia privada antes de desinstalar. No compartas la imagen de flash como música. '
            'El selector puede entregar el archivo a otro proveedor. No podemos verificar su recepción. '
            'Si la entrega se interrumpe, revisa el destino antes de repetir.',
          ),
          const Text('Estudio', style: TextStyle(fontWeight: FontWeight.bold)),
          const Text(
            'Elige una parte y una capa. La cinta muestra qué capas pertenecen al arreglo. Solo tiene prioridad sobre SONG y SONG sobre silencio. Cambiar notas modifica todas las vueltas del patrón. El historial conserva las ramas al deshacer y volver a editar.',
          ),
          const Text(
            'Primera copia de G1',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const Text(
            'Decide qué toma persistida conservar. Si hay cambios pendientes en RAM o dudas sobre el acceso, detente. '
            'Conserva el ZIP original en otro soporte. Usa Verificar copia para comprobar su integridad '
            'y Comparar imágenes para cotejar dos capturas de la misma toma.',
          ),
          const Text('Créditos', style: TextStyle(fontWeight: FontWeight.bold)),
          const Text(
            'Perfil $_profile · Motor de audio original de Jake Handy. Muestras CC0: Karoryfer Samples, sfzinstruments, '
            'Versilian Studios, Dr. Narayan Bhagawan Raikar y colaboradores de Discord SFZ GM Bank, '
            'bigcat Instruments e itsclipping.',
          ),
          const ExpansionTile(
            title: Text('Licencia MIT del motor original'),
            children: [SelectableText(_license)],
          ),
          TextButton(
            onPressed: () => showLicensePage(
              context: context,
              applicationName: 'G1 Companion',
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
