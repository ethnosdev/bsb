import 'dart:io';

const bsbTablesPath = 'bsb_tables/bsb_tables.tsv';

/// Loads [path] (skipping the header row), splits each row on `\t`, and sorts
/// rows by `(Heb Sort, Greek Sort, BSB Sort)`.
List<List<String>> loadSortedBsbTableRows({String path = bsbTablesPath}) {
  final file = File(path);
  final lines = file.readAsLinesSync();
  final keyed =
      <({double heb, double greek, double bsb, List<String> cols})>[];

  for (int i = 1; i < lines.length; i++) {
    final line = lines[i];
    if (line.isEmpty) continue;
    final cols = line.split('\t');
    keyed.add((
      heb: double.parse(cols[0]),
      greek: double.parse(cols[1]),
      bsb: double.parse(cols[2]),
      cols: cols,
    ));
  }

  keyed.sort((a, b) {
    final hebCmp = a.heb.compareTo(b.heb);
    if (hebCmp != 0) return hebCmp;
    final greekCmp = a.greek.compareTo(b.greek);
    if (greekCmp != 0) return greekCmp;
    return a.bsb.compareTo(b.bsb);
  });

  return [for (final item in keyed) item.cols];
}
