/// Models for the `/api/thoughts/*` API.
///
/// Three-level hierarchy used by the Reset / Ghost-Breaking flow:
///   L0 Category -> L1 Signal -> L2/L3 Thought (with three card variants:
///   `ground`, `reframe`, `release`, `take_action`).
class ThoughtCategory {
  final String id;
  final String slug;
  final String name;
  final String description;
  final String iconUrl;
  final int sortOrder;

  const ThoughtCategory({
    required this.id,
    required this.slug,
    required this.name,
    required this.description,
    required this.iconUrl,
    required this.sortOrder,
  });

  factory ThoughtCategory.fromJson(Map<String, dynamic> json) {
    return ThoughtCategory(
      id: _stringValue(json['id'] ?? json['uuid'] ?? json['category_id']),
      slug: _stringValue(json['slug']),
      name: _stringValue(json['name'] ?? json['title'] ?? json['category_name']),
      description: _stringValue(json['description']),
      iconUrl: _stringValue(json['icon_url'] ?? json['iconUrl']),
      sortOrder: _intValue(json['sort_order'] ?? json['sortOrder']),
    );
  }
}

/// Image renderer hint sent by the admin tool. The asset itself can be either
/// an SVG or a Lottie JSON; the format string tells the UI which renderer to
/// pick. Falls back to [unknown] when the field is missing or unrecognized.
enum ThoughtSignalImageFormat { svg, lottie, unknown }

ThoughtSignalImageFormat _parseImageFormat(dynamic raw) {
  if (raw == null) return ThoughtSignalImageFormat.unknown;
  final value = raw.toString().trim().toLowerCase();
  switch (value) {
    case 'svg':
      return ThoughtSignalImageFormat.svg;
    case 'lottie':
      return ThoughtSignalImageFormat.lottie;
    default:
      return ThoughtSignalImageFormat.unknown;
  }
}

class ThoughtSignal {
  final String id;
  final String l0Id;
  final String slug;
  final String name;
  final String description;
  final int sortOrder;
  final String? imageUrl;
  final ThoughtSignalImageFormat imageFormat;
  final String? themeColor;
  final bool isActive;

  const ThoughtSignal({
    required this.id,
    required this.l0Id,
    required this.slug,
    required this.name,
    required this.description,
    required this.sortOrder,
    this.imageUrl,
    this.imageFormat = ThoughtSignalImageFormat.unknown,
    this.themeColor,
    this.isActive = true,
  });

  /// Convenience: true when the signal has a usable image asset paired with
  /// an explicit [ThoughtSignalImageFormat] (svg or lottie).
  bool get hasImage =>
      imageUrl != null &&
      imageUrl!.isNotEmpty &&
      imageFormat != ThoughtSignalImageFormat.unknown;

  factory ThoughtSignal.fromJson(Map<String, dynamic> json) {
    return ThoughtSignal(
      id: _stringValue(json['id'] ?? json['uuid'] ?? json['signal_id']),
      l0Id: _stringValue(json['l0_id'] ?? json['l0Id'] ?? json['category_id']),
      slug: _stringValue(json['slug']),
      name: _stringValue(json['name'] ?? json['title'] ?? json['signal_name']),
      description: _stringValue(json['description']),
      sortOrder: _intValue(json['sort_order'] ?? json['sortOrder']),
      imageUrl: _nullableString(json['image_url'] ?? json['imageUrl']),
      imageFormat: _parseImageFormat(json['image_format'] ?? json['imageFormat']),
      themeColor: _nullableString(json['theme_color'] ?? json['themeColor']),
      isActive: _boolValue(json['is_active'] ?? json['isActive'], fallback: true),
    );
  }
}

class Thought {
  final String id;
  final String l0Id;
  final String l1Id;
  final String title;
  final String ground;
  final String reframe;
  final String release;
  final String takeAction;
  final String lottieUrl;
  final String externalId;
  final String assetCode;
  final String pendingAssetCode;
  final double? score;

  const Thought({
    required this.id,
    required this.l0Id,
    required this.l1Id,
    required this.title,
    required this.ground,
    required this.reframe,
    required this.release,
    this.takeAction = '',
    this.lottieUrl = '',
    this.externalId = '',
    this.assetCode = '',
    this.pendingAssetCode = '',
    this.score,
  });

  factory Thought.fromJson(Map<String, dynamic> json) {
    return Thought(
      id: _stringValue(json['id'] ?? json['uuid'] ?? json['thought_external_id']),
      l0Id: _stringValue(json['l0_id'] ?? json['l0Id'] ?? json['category_id']),
      l1Id: _stringValue(json['l1_id'] ?? json['l1Id'] ?? json['signal_id']),
      title: _stringValue(json['title'] ?? json['thought_title']),
      ground: _stringValue(json['ground']),
      reframe: _stringValue(json['reframe']),
      release: _stringValue(json['release']),
      takeAction: _stringValue(json['take_action'] ?? json['takeAction']),
      lottieUrl: _stringValue(json['lottie_url'] ?? json['lottieUrl']),
      externalId: _stringValue(json['external_id'] ?? json['externalId']),
      assetCode: _stringValue(json['asset_code'] ?? json['assetCode']),
      pendingAssetCode: _stringValue(
        json['pending_asset_code'] ?? json['pendingAssetCode'],
      ),
      score: _doubleOrNull(json['score']),
    );
  }
}

/// Result of `GET /api/thoughts/map` — full nested L0->L1->L2 hierarchy.
///
/// Each [ThoughtMapCategory] embeds its [ThoughtMapSignal] children, which in
/// turn embed up to 50 [Thought] entries.
class ThoughtMapCategory {
  final String id;
  final String slug;
  final String name;
  final List<ThoughtMapSignal> signals;

  const ThoughtMapCategory({
    required this.id,
    required this.slug,
    required this.name,
    required this.signals,
  });

  factory ThoughtMapCategory.fromJson(Map<String, dynamic> json) {
    final l0 = json['l0'] is Map<String, dynamic>
        ? json['l0'] as Map<String, dynamic>
        : (json['l0'] is Map ? Map<String, dynamic>.from(json['l0'] as Map) : null);

    final id = _stringValue(
      l0?['id'] ?? json['id'] ?? json['uuid'] ?? json['category_id'] ?? l0?['uuid'],
    );
    final slug = _stringValue(l0?['slug'] ?? json['slug']);
    final name = _stringValue(
      l0?['name'] ?? json['name'] ?? json['category_name'] ?? l0?['title'],
    );

    final signalsRaw = json['signals'] ?? l0?['signals'];
    return ThoughtMapCategory(
      id: id,
      slug: slug,
      name: name,
      signals: signalsRaw is List
          ? signalsRaw
              .whereType<Map>()
              .map(
                (item) =>
                    ThoughtMapSignal.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList()
          : const <ThoughtMapSignal>[],
    );
  }
}

class ThoughtMapSignal {
  final String id;
  final String slug;
  final String name;
  final List<Thought> thoughts;
  final String? imageUrl;
  final ThoughtSignalImageFormat imageFormat;
  final String? themeColor;
  final bool isActive;

  const ThoughtMapSignal({
    required this.id,
    required this.slug,
    required this.name,
    required this.thoughts,
    this.imageUrl,
    this.imageFormat = ThoughtSignalImageFormat.unknown,
    this.themeColor,
    this.isActive = true,
  });

  bool get hasImage =>
      imageUrl != null &&
      imageUrl!.isNotEmpty &&
      imageFormat != ThoughtSignalImageFormat.unknown;

  factory ThoughtMapSignal.fromJson(Map<String, dynamic> json) {
    final l1 = json['l1'] is Map<String, dynamic>
        ? json['l1'] as Map<String, dynamic>
        : (json['l1'] is Map ? Map<String, dynamic>.from(json['l1'] as Map) : null);

    final id = _stringValue(
      l1?['id'] ?? json['id'] ?? json['uuid'] ?? json['signal_id'] ?? l1?['uuid'],
    );
    final slug = _stringValue(l1?['slug'] ?? json['slug']);
    final name = _stringValue(
      l1?['name'] ?? json['name'] ?? json['signal_name'] ?? l1?['title'],
    );

    final thoughtsRaw = json['thoughts'] ?? l1?['thoughts'];
    final imageUrl = _nullableString(
      l1?['image_url'] ?? l1?['imageUrl'] ?? json['image_url'] ?? json['imageUrl'],
    );
    final imageFormat = _parseImageFormat(
      l1?['image_format'] ?? l1?['imageFormat'] ?? json['image_format'] ?? json['imageFormat'],
    );
    final themeColor = _nullableString(
      l1?['theme_color'] ?? l1?['themeColor'] ?? json['theme_color'] ?? json['themeColor'],
    );
    final isActive = _boolValue(
      l1?['is_active'] ?? l1?['isActive'] ?? json['is_active'] ?? json['isActive'],
      fallback: true,
    );

    return ThoughtMapSignal(
      id: id,
      slug: slug,
      name: name,
      thoughts: thoughtsRaw is List
          ? thoughtsRaw
              .whereType<Map>()
              .map(
                (item) => Thought.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList()
          : const <Thought>[],
      imageUrl: imageUrl,
      imageFormat: imageFormat,
      themeColor: themeColor,
      isActive: isActive,
    );
  }
}

/// Convenience wrapper around the top-level list returned by
/// `GET /api/thoughts/map`.
class ThoughtMap {
  final List<ThoughtMapCategory> categories;

  const ThoughtMap({required this.categories});

  factory ThoughtMap.fromList(List<dynamic> raw) {
    return ThoughtMap(
      categories: raw
          .whereType<Map>()
          .map(
            (item) =>
                ThoughtMapCategory.fromJson(Map<String, dynamic>.from(item)),
          )
          .toList(),
    );
  }
}

/// Renderer hint for a [ThoughtAsset]. Falls back to [unknown] when the API
/// returns a value the app doesn't recognize (so future formats don't crash
/// older clients).
enum ThoughtAssetFormat { svg, lottie, unknown }

ThoughtAssetFormat _parseAssetFormat(dynamic raw) {
  if (raw == null) return ThoughtAssetFormat.unknown;
  switch (raw.toString().trim().toLowerCase()) {
    case 'svg':
      return ThoughtAssetFormat.svg;
    case 'lottie':
      return ThoughtAssetFormat.lottie;
    default:
      return ThoughtAssetFormat.unknown;
  }
}

/// Entry in the global asset pool. Screens reference these by [code] and let
/// the API resolve to a concrete [url].
class ThoughtAsset {
  final String code;
  final ThoughtAssetFormat format;
  final String url;
  final String? description;

  const ThoughtAsset({
    required this.code,
    required this.format,
    required this.url,
    this.description,
  });

  factory ThoughtAsset.fromJson(Map<String, dynamic> json) {
    return ThoughtAsset(
      code: _stringValue(json['code'] ?? json['asset_code']),
      format: _parseAssetFormat(json['format'] ?? json['asset_format']),
      url: _stringValue(json['url'] ?? json['asset_url']),
      description: _nullableString(json['description']),
    );
  }
}

String _stringValue(dynamic value) => value?.toString().trim() ?? '';

String? _nullableString(dynamic value) {
  if (value == null) return null;
  final s = value.toString().trim();
  return s.isEmpty ? null : s;
}

int _intValue(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

double? _doubleOrNull(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString());
}

bool _boolValue(dynamic value, {required bool fallback}) {
  if (value == null) return fallback;
  if (value is bool) return value;
  if (value is num) return value != 0;
  final normalized = value.toString().trim().toLowerCase();
  if (normalized.isEmpty) return fallback;
  if (normalized == 'true' || normalized == '1' || normalized == 'yes') {
    return true;
  }
  if (normalized == 'false' || normalized == '0' || normalized == 'no') {
    return false;
  }
  return fallback;
}
