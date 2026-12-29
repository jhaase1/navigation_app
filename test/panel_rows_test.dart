import 'package:flutter_test/flutter_test.dart';
import 'package:navigation_app/utils/panel_rows.dart';

void main() {
  const basic = [
    [1, 6, 11, 16],
    [2, 3, 4],
    [21, 22],
  ];
  const basicVisible = [1, 2, 3, 4, 6, 11, 16, 21, 22];

  test('no authored rows means no arrangement', () {
    expect(arrangeRows(null, basicVisible), isNull);
  });

  test('all visible: rows drawn exactly as authored', () {
    expect(arrangeRows(basic, basicVisible), basic);
  });

  test('a hidden index is removed and its row closes up', () {
    expect(arrangeRows(basic, [1, 2, 4, 6, 11, 16, 21, 22]), [
      [1, 6, 11, 16],
      [2, 4],
      [21, 22],
    ]);
  });

  test('an index in two rows is kept at its first occurrence only', () {
    expect(
        arrangeRows([
          [1, 2],
          [2, 3],
        ], [1, 2, 3]),
        [
          [1, 2],
          [3],
        ]);
  });

  test('a row with nothing visible is dropped', () {
    expect(arrangeRows(basic, [1, 6, 11, 16, 21, 22]), [
      [1, 6, 11, 16],
      [21, 22],
    ]);
  });

  test('every row empty means no arrangement', () {
    expect(arrangeRows(basic, [5, 10]), isNull);
  });

  test('leftovers fill the last row to the grid width, then wrap', () {
    // width 4 (row 1); last row [21, 22] takes 5 and 7, then 9 wraps.
    expect(arrangeRows(basic, [...basicVisible, 9, 7, 5]), [
      [1, 6, 11, 16],
      [2, 3, 4],
      [21, 22, 5, 7],
      [9],
    ]);
  });

  test('leftovers never widen the grid', () {
    final rows = arrangeRows([
      [1, 2],
    ], [1, 2, 3, 4, 5])!;
    expect(rows, [
      [1, 2],
      [3, 4],
      [5],
    ]);
    expect(rows.every((r) => r.length <= 2), isTrue);
  });

  test('every visible index appears exactly once', () {
    final visible = [1, 2, 3, 4, 6, 7, 8, 9, 11, 30];
    final rows = arrangeRows(basic, visible)!;
    final flat = rows.expand((r) => r).toList();
    expect(flat.toSet(), visible.toSet());
    expect(flat.length, visible.length);
  });
}
