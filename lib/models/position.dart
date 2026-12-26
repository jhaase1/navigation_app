/// One way of shooting a spot: a preset per camera. The operator picks one
/// per service on the Service tab, and every framing cue for the spot fires
/// it. A camera missing from [presets] has no shot in this framing.
class Framing {
  final String id;
  final String name;
  // cameraIp → preset index (0-based, 0–99)
  final Map<String, int> presets;

  Framing({required this.id, required this.name, Map<String, int>? presets})
      : presets = presets ?? {};

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'presets': Map<String, dynamic>.from(presets),
      };

  /// Strict: a framing that cannot be fired as written is refused here, so a
  /// bad backup is malformed rather than a dropdown that throws on Sunday.
  factory Framing.fromJson(Map<String, dynamic> json) {
    final raw = json['presets'];
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('framing "presets" must be an object');
    }
    return Framing(
      id: json['id'] as String,
      name: json['name'] as String,
      presets: raw.map((ip, preset) {
        if (preset is! int || preset < 0 || preset > 99) {
          throw FormatException('framing preset for $ip must be 0-99');
        }
        return MapEntry(ip, preset);
      }),
    );
  }
}

String generateFramingId() => DateTime.now().microsecondsSinceEpoch.toString();

class Position {
  final String id;
  final String name;
  // Empty for an ordinary spot. Order is display order and nothing else.
  final List<Framing> framings;

  Position({required this.id, required this.name, List<Framing>? framings})
      : framings = framings ?? [];

  Framing? framingById(String? framingId) =>
      framings.where((f) => f.id == framingId).firstOrNull;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        // Omitted when empty, so a spot without framings is stored byte for
        // byte as before framings existed.
        if (framings.isNotEmpty)
          'framings': framings.map((f) => f.toJson()).toList(),
      };

  factory Position.fromJson(Map<String, dynamic> json) {
    final framings = (json['framings'] as List<dynamic>? ?? const [])
        .map((f) => Framing.fromJson(f as Map<String, dynamic>))
        .toList();
    final ids = <String>{};
    for (final f in framings) {
      if (!ids.add(f.id)) {
        throw FormatException('duplicate framing id "${f.id}"');
      }
    }
    return Position(
      id: json['id'] as String,
      name: json['name'] as String,
      framings: framings,
    );
  }
}

String generatePositionId() => DateTime.now().microsecondsSinceEpoch.toString();
