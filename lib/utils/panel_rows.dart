/// Turns an operator's authored rows for one device and the device's visible
/// indices (already allow-listed and hidden-filtered) into the rows the panel
/// draws.
///
/// 1. Each authored row keeps only visible indices, in row order; an index in
///    more than one row is kept at its first occurrence only.
/// 2. Empty rows are dropped. If none remain, returns `null`: the caller uses
///    the automatic flow for every visible index.
/// 3. The grid is as wide as the longest remaining row.
/// 4. Visible indices in no row, ascending, fill the last row up to that
///    width, then continue in new rows of that width. They never widen it.
List<List<int>>? arrangeRows(List<List<int>>? authored, List<int> visible) {
  if (authored == null) return null;
  final visibleSet = visible.toSet();
  final placed = <int>{};
  final rows = <List<int>>[];
  for (final row in authored) {
    final kept = [
      for (final i in row)
        if (visibleSet.contains(i) && placed.add(i)) i,
    ];
    if (kept.isNotEmpty) rows.add(kept);
  }
  if (rows.isEmpty) return null;

  final cols = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
  final leftovers = visible.where((i) => !placed.contains(i)).toList()..sort();
  for (final i in leftovers) {
    if (rows.last.length >= cols) rows.add(<int>[]);
    rows.last.add(i);
  }
  return rows;
}
