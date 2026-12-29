class OperatorProfile {
  static const defaultId = 'default';

  final String id;
  final String name;

  /// Maps device storageKey → ordered list of item indices visible to this operator.
  /// A device with no entry here is unrestricted and shows all of its items —
  /// this applies to every operator, including the Default operator, until a
  /// selection is explicitly saved for that device via Manage Operators.
  final Map<String, List<int>> items;

  /// Maps device storageKey → ordered rows of item indices: how this
  /// operator's Panel lays the device's buttons out. A device with no entry
  /// uses the automatic flow. Authored in the config file; Manage Operators
  /// carries it through unchanged. See `arrangeRows` for how it is drawn.
  final Map<String, List<List<int>>> rows;

  const OperatorProfile({
    required this.id,
    required this.name,
    this.items = const {},
    this.rows = const {},
  });

  bool get isDefault => id == defaultId;

  OperatorProfile copyWith({
    String? name,
    Map<String, List<int>>? items,
    Map<String, List<List<int>>>? rows,
  }) =>
      OperatorProfile(
        id: id,
        name: name ?? this.name,
        items: items ?? this.items,
        rows: rows ?? this.rows,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'items': items.map((k, v) => MapEntry(k, v)),
        // Omitted when empty so a profile without a layout serializes exactly
        // as it did before this field existed.
        if (rows.isNotEmpty) 'rows': rows.map((k, v) => MapEntry(k, v)),
      };

  /// Validates eagerly: a malformed `items` or `rows` throws here, where
  /// `ConfigBundle.fromJsonValidated` turns it into an `AppFault`, instead of
  /// on first read in the middle of a service.
  factory OperatorProfile.fromJson(Map<String, dynamic> j) => OperatorProfile(
        id: j['id'] as String,
        name: j['name'] as String,
        items: (j['items'] as Map<String, dynamic>? ?? {})
            .map((k, v) => MapEntry(k, _intList(v, 'items.$k'))),
        rows: (j['rows'] as Map<String, dynamic>? ?? {})
            .map((k, v) => MapEntry(k, _rowList(v, 'rows.$k'))),
      );

  static List<int> _intList(Object? v, String where) {
    if (v is! List) throw FormatException('"$where" is not a list');
    return [
      for (final e in v)
        e is int ? e : throw FormatException('"$where" holds $e, not an integer'),
    ];
  }

  static List<List<int>> _rowList(Object? v, String where) {
    if (v is! List) throw FormatException('"$where" is not a list');
    return [for (var r = 0; r < v.length; r++) _intList(v[r], '$where[$r]')];
  }

  static const defaultProfile = OperatorProfile(
    id: defaultId,
    name: 'Default',
  );
}

String generateOperatorId() => DateTime.now().microsecondsSinceEpoch.toString();
