import 'package:flutter_test/flutter_test.dart';
import 'package:fm1_companion/library.dart';
import 'package:fm1_companion/session.dart';

void main() {
  final rows = <Json>[
    {
      'id': '1',
      'nombre': 'Bruma',
      'tipo': 'bin',
      'origen': 'Sin referencia externa',
      'importada': 1704067200,
      'colecciones': ['Sesión'],
    },
    {
      'id': '2',
      'nombre': 'Bruma',
      'tipo': 'zip',
      'captura': '2023-02-01T12:00Z',
      'importada': 1704067201,
      'colecciones': [],
    },
    {'id': '3', 'error': 'Falta paquete'},
  ];
  test(
    'filtra las ocasiones sin fusionarlas por nombre ni confundir fechas',
    () {
      expect(filterTakes(rows, query: 'BRUMA').map((r) => r['id']), ['2', '1']);
      expect(
        filterTakes(
          rows,
          date: '2023-02',
          collection: 'Sin colección',
        ).single['id'],
        '2',
      );
      expect(
        filterTakes(
          rows,
          date: '2024-01',
          status: 'Local sin referencia',
          type: 'bin',
        ).single['id'],
        '1',
      );
      expect(filterTakes(rows, collection: 'Sesión', type: 'zip'), isEmpty);
      expect(takeDetails(rows.first), contains('Captura: Desconocida'));
    },
  );
  test('la ficha dañada sigue accesible sin afirmar integridad', () {
    final row = filterTakes(rows, status: 'Dañada').single;
    expect(takeDetails(row), contains('Falta paquete'));
    expect(takeDetails(row), isNot(contains('Verificada:')));
  });
}
