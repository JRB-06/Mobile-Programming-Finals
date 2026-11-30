import 'package:uuid/uuid.dart';

/// Same order_ref always maps to the same id, so a rerun hits place_order's idempotent path.
String seedOrderId(String orderRef) =>
    const Uuid().v5(Namespace.url.value, 'lospollos-seed:$orderRef');

/// Identity of a variant: owner (name or id) + purity (one decimal) + size label.
String variantKey(String owner, Object purity, String sizeLabel) =>
    '$owner|${(purity is num ? purity : double.parse('$purity')).toStringAsFixed(1)}|$sizeLabel';

/// Parses CSV text into one map per data row, keyed by the header row.
/// Blank lines are skipped; a row whose field count differs from the header throws.
List<Map<String, String>> parseCsv(String text) {
  // Excel "CSV UTF-8" adds a BOM.
  if (text.startsWith('\u{FEFF}')) {
    text = text.substring(1);
  }
  final rows = <({int line, List<String> cells})>[];
  var cells = <String>[], cell = StringBuffer();
  var quoted = false, inQuotes = false;
  var line = 1, rowLine = 1;

  void endRow() {
    if (cells.isNotEmpty || cell.isNotEmpty || quoted) {
      rows.add((line: rowLine, cells: [...cells, cell.toString()]));
    }
    cells = [];
    cell = StringBuffer();
    quoted = false;
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (inQuotes && c == '"' && i + 1 < text.length && text[i + 1] == '"') {
      cell.write('"');
      i++;
    } else if (inQuotes && c == '"') {
      inQuotes = false;
    } else if (inQuotes) {
      if (c == '\n') line++;
      cell.write(c);
    } else if (c == '"') {
      inQuotes = quoted = true;
    } else if (c == ',') {
      cells.add(cell.toString());
      cell = StringBuffer();
      quoted = false;
    } else if (c == '\n') {
      endRow();
      rowLine = ++line;
    } else if (c != '\r') {
      cell.write(c);
    }
  }
  if (inQuotes) throw FormatException('Line $rowLine: unterminated quote');
  endRow();

  final header = rows.isEmpty ? <String>[] : rows.first.cells;
  return [
    for (final row in rows.skip(1))
      row.cells.length == header.length
          ? {for (var j = 0; j < header.length; j++) header[j]: row.cells[j]}
          : throw FormatException(
              'Line ${row.line}: expected ${header.length} fields, got ${row.cells.length}',
            ),
  ];
}
