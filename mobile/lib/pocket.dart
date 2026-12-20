import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

const graphite = Color(0xff202825);
const paper = Color(0xffeff1ed);
const pine = Color(0xff00695c);
const ink = Color(0xff19231f);
const tracks = [
  Color(0xff00796b),
  Color(0xff7752ac),
  Color(0xffa26000),
  Color(0xff3262a5),
  Color(0xffae3968),
];
Color strip(int id) => tracks[(id - 1) % tracks.length];
String digits(int n) => n.toString().padLeft(2, '0');
String durationLabel(num seconds) => seconds < 1
    ? '${seconds.toStringAsFixed(2).replaceAll(".", ",")} s'
    : '${digits(seconds.round() ~/ 60)}:${digits(seconds.round() % 60)}';
typedef Data = Map<String, dynamic>;
typedef Apply = void Function(Data action, String title);

ThemeData pocketTheme() => ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: pine,
    primary: pine,
    surface: Colors.white,
    onSurface: ink,
  ),
  scaffoldBackgroundColor: paper,
  appBarTheme: const AppBarTheme(
    backgroundColor: paper,
    foregroundColor: ink,
    surfaceTintColor: Colors.transparent,
    centerTitle: false,
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
  ),
  navigationBarTheme: const NavigationBarThemeData(
    backgroundColor: Colors.white,
    indicatorColor: Color(0xffc7ecdf),
    height: 72,
  ),
);

class Plate extends StatelessWidget {
  const Plate(this.data, this.title, this.tag, {super.key});
  final Data data;
  final String title, tag;
  @override
  Widget build(BuildContext context) {
    final song = data['SONG'];
    final active = song['activo'] == true;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: graphite,
        borderRadius: BorderRadius.circular(16),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(
          color: paper,
          fontSize: 15,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                for (int i = 0; i < 5; i++)
                  Transform(
                    transform: Matrix4.skewX(-.3),
                    child: Container(
                      width: 6,
                      height: 20,
                      margin: const EdgeInsets.only(right: 3),
                      color: Color.lerp(tracks[i], Colors.white, .36),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tag,
              style: const TextStyle(color: Color(0xffc2d3cb), fontSize: 13),
            ),
            const Divider(height: 28, color: Color(0xff505d55)),
            Wrap(
              spacing: 18,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${data["bpm"]} BPM',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 24,
                    color: Color(0xffa3e6cf),
                  ),
                ),
                Text('${data["compas"]}', style: const TextStyle(fontSize: 19)),
                Text(
                  durationLabel(data['duracion_segundos']),
                  style: const TextStyle(fontSize: 19),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${data["modo"]}   ·   ${active ? "SONG   ·   ${song["capas_por_parte"].length} partes" : "Una vuelta   ·   SONG inactivo"}',
            ),
          ],
        ),
      ),
    );
  }
}

class Tape extends StatefulWidget {
  const Tape({
    super.key,
    required this.data,
    required this.layer,
    required this.section,
    required this.pick,
    this.apply,
    this.playingPart,
  });
  final Data data;
  final int layer, section;
  final int? playingPart;
  final void Function(int layer, int section) pick;
  final Apply? apply;
  @override
  State<Tape> createState() => _TapeState();
}

class _TapeState extends State<Tape> {
  bool list = false;
  final scroll = ScrollController();
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(Tape oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.section != oldWidget.section) reveal();
  }

  void reveal() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !scroll.hasClients) return;
    final p = scroll.position;
    final left = (widget.section - 1) * 48.0;
    final dest = left.clamp(p.pixels - 48, p.pixels + p.viewportDimension - 48);
    if (dest == left && left >= p.pixels) return;
    final goal = (left < p.pixels ? left : left + 48 - p.viewportDimension)
        .clamp(0.0, p.maxScrollExtent);
    if (MediaQuery.disableAnimationsOf(context)) {
      scroll.jumpTo(goal);
    } else {
      scroll.animateTo(
        goal,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final List layers = d['capas'];
    final active = d['SONG']['activo'] == true;
    final Data? arrangement = d['music']?['arrangement'];
    final List audible = d['SONG']['capas_por_parte'];
    final stored = active && arrangement != null;
    final List parts = stored ? arrangement['parts'] : audible;
    final id = widget.layer;
    final selected = widget.section;
    final n = parts.length;
    final edit = widget.apply;
    bool contains(int part, int layer) =>
        parts[part - 1].contains(layer) ||
        (stored && !arrangement['known_layers'].contains(layer));
    String name(Data l) => l['instrumento'] ?? 'Código ${l["parte"]}';
    void choose(int i, int j) {
      HapticFeedback.selectionClick();
      widget.pick(i, j);
    }

    String description(int j) {
      final names = layers
          .where((l) => contains(j, l['capa']))
          .map((l) => '${digits(l["capa"])} ${name(l)}');
      return names.isEmpty ? 'Sin capas' : names.join(' · ');
    }

    Future<void> change(String title, Data operation) async {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: const SingleChildScrollView(
            child: Text(
              'Cambia el arreglo de esta revisión. Las partes comparten las mismas notas. La toma original se conserva.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Aplicar'),
            ),
          ],
        ),
      );
      if (ok == true && mounted && widget.data == d) {
        edit?.call({
          'op': 'revise',
          'changes': [operation],
        }, title);
      }
    }

    Widget action(String label, String op, {int? to}) => OutlinedButton(
      onPressed: () => change('$label · Parte $selected', {
        'op': op,
        'section': selected,
        'to': ?to,
      }),
      child: Text(label),
    );
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final narrow = scale > 1.3 || MediaQuery.sizeOf(context).width < 340;
    final showList = list || narrow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              active ? 'Arreglo' : 'Capas',
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
            ),
            if (!narrow && active)
              TextButton.icon(
                onPressed: () {
                  setState(() => list = !list);
                  reveal();
                },
                icon: Icon(
                  showList
                      ? Icons.grid_view_rounded
                      : Icons.format_list_bulleted,
                  size: 20,
                ),
                label: Text(showList ? 'Cinta' : 'Lista'),
              ),
          ],
        ),
        if (layers.isEmpty)
          const Text(
            'Sin capas numeradas. Las notas pueden usar el instrumento actual.',
          ),
        if (active && layers.isNotEmpty && !showList)
          Material(
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            color: Colors.white,
            child: Row(
              children: [
                SizedBox(
                  width: 112,
                  child: Column(
                    children: [
                      const SizedBox(
                        height: 48,
                        child: Center(
                          child: Text(
                            'CAPA',
                            style: TextStyle(
                              fontSize: 12,
                              letterSpacing: 1.6,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      for (final l in layers)
                        InkWell(
                          onTap: () => choose(l['capa'], selected),
                          child: Semantics(
                            selected: id == l['capa'],
                            button: true,
                            child: Container(
                              height: 48,
                              alignment: Alignment.centerLeft,
                              padding: const EdgeInsets.only(left: 7),
                              decoration: BoxDecoration(
                                border: Border(
                                  left: BorderSide(
                                    color: strip(l['capa']),
                                    width: 4,
                                  ),
                                ),
                                color: l['capa'] == id
                                    ? const Color(0xffdaefe7)
                                    : null,
                              ),
                              child: Text(
                                '${digits(l["capa"])}  ${name(l)}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: id == l['capa']
                                      ? FontWeight.bold
                                      : FontWeight.w500,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    controller: scroll,
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (int j = 1; j <= n; j++)
                          Semantics(
                            button: true,
                            selected: selected == j,
                            label: 'Parte $j de $n. ${description(j)}',
                            excludeSemantics: true,
                            onTap: () => choose(id, j),
                            child: InkWell(
                              onTap: () => choose(id, j),
                              child: Container(
                                width: 48,
                                decoration: BoxDecoration(
                                  color: selected == j
                                      ? const Color(0xffe6f4ef)
                                      : null,
                                  border: Border.symmetric(
                                    vertical: BorderSide(
                                      color: selected == j ? pine : paper,
                                      width: selected == j ? 2 : 0.5,
                                    ),
                                  ),
                                ),
                                child: Column(
                                  children: [
                                    Container(
                                      height: 48,
                                      alignment: Alignment.center,
                                      color: j == selected ? pine : null,
                                      child: Text(
                                        '${widget.playingPart == j ? "▸" : ""}${digits(j)}',
                                        style: TextStyle(
                                          color: j == selected
                                              ? Colors.white
                                              : ink,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                    for (final l in layers)
                                      Center(
                                        child: SizedBox(
                                          height: 48,
                                          child: Center(
                                            child: contains(j, l['capa'])
                                                ? Container(
                                                    height: 22,
                                                    width: 36,
                                                    decoration: BoxDecoration(
                                                      color: strip(l['capa']),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            5,
                                                          ),
                                                    ),
                                                    child:
                                                        j == selected &&
                                                            l['capa'] == id
                                                        ? const Icon(
                                                            Icons.check,
                                                            color: Colors.white,
                                                            size: 18,
                                                          )
                                                        : null,
                                                  )
                                                : const Text(
                                                    '–',
                                                    style: TextStyle(
                                                      color: Color(0xff60716a),
                                                    ),
                                                  ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (active && showList)
          for (int j = 1; j <= n; j++)
            ListTile(
              selected: selected == j,
              title: Text('Parte $j'),
              subtitle: Text(description(j)),
              trailing: j == selected ? const Icon(Icons.check_circle) : null,
              onTap: () => choose(id, j),
            ),
        if (active && n > 0)
          Row(
            children: [
              IconButton(
                tooltip: 'Parte anterior',
                onPressed: selected > 1 ? () => choose(id, selected - 1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  'Parte $selected de $n',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: 'Parte siguiente',
                onPressed: selected < n ? () => choose(id, selected + 1) : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        if (!active || showList)
          for (final l in layers)
            ListTile(
              selected: id == l['capa'],
              onTap: () => choose(l['capa'], selected),
              leading: Text(digits(l['capa'])),
              title: Text(name(l)),
              subtitle: Text(
                '${l["notas"]} ataques · ${l["efectiva"] == false ? "Omitida por H1" : "Patrón activo"}',
              ),
              trailing: id == l['capa'] ? const Icon(Icons.check_circle) : null,
            ),
        if (active && id > 0 && selected <= n)
          for (final l in layers.where((l) => l['capa'] == id))
            Text(
              '${digits(id)} ${name(l)} · ${stored ? (contains(selected, id) ? "Incluida" : "Excluida") : "Máscara de reproducción"} · ${l["notas"]} ataques en el patrón',
            ),
        if (edit != null) ...[
          const Divider(height: 24),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (stored && id > 0 && selected <= n)
                FilledButton.tonal(
                  onPressed: () => change(
                    'Cambiar capa $id en parte $selected',
                    {'op': 'toggle', 'layer': id, 'section': selected},
                  ),
                  child: Text(
                    contains(selected, id)
                        ? 'Excluir capa $id'
                        : 'Incluir capa $id',
                  ),
                ),
              if (active) ...[
                if (n < 16) action('Duplicar', 'duplicate'),
                if (selected > 1)
                  action('Mover antes', 'move', to: selected - 1),
                if (selected < n)
                  action('Mover después', 'move', to: selected + 1),
                if (n > 1) action('Quitar', 'remove'),
              ],
              OutlinedButton(
                onPressed: () => change(
                  active ? 'Desactivar SONG' : 'Activar SONG',
                  {'op': 'song', 'enabled': !active},
                ),
                child: Text(active ? 'Desactivar SONG' : 'Activar SONG'),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
