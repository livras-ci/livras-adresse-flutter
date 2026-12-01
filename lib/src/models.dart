import 'dart:ui' show Color;

/// Formes échangées avec les routes du sélecteur (`/v1/address-sessions/current…`),
/// telles que décrites dans `CONTRAT_SELECTEUR_ADRESSE.md` et `openapi.yaml`.

enum LivrasSessionStatus { open, confirmed, expired }

/// Le partenaire tel que le client le voit : nom, logo et couleurs déjà rendues lisibles par Livras.
class LivrasPartner {
  const LivrasPartner({
    required this.name,
    required this.initials,
    required this.logoUrl,
    required this.color,
    required this.onColor,
  });

  factory LivrasPartner.fromJson(Map<String, dynamic> j) => LivrasPartner(
    name: j['name'] as String,
    initials: j['initials'] as String? ?? '',
    logoUrl: j['logo_url'] as String?,
    color: parseHexColor(j['color'] as String?) ?? livrasGreen,
    onColor: parseHexColor(j['on_color'] as String?) ?? livrasInk,
  );

  final String name;
  final String initials;
  final String? logoUrl;

  /// Couleur réellement utilisée, déjà rendue lisible par Livras.
  final Color color;

  /// Texte posé sur [color] : noir ou blanc.
  final Color onColor;
}

/// L'adresse de la boutique, fixée par le partenaire.
class LivrasPickup {
  const LivrasPickup({required this.name, required this.address, required this.latitude, required this.longitude});

  factory LivrasPickup.fromJson(Map<String, dynamic> j) => LivrasPickup(
    name: j['name'] as String,
    address: j['address'] as String,
    latitude: (j['latitude'] as num).toDouble(),
    longitude: (j['longitude'] as num).toDouble(),
  );

  final String name;
  final String address;
  final double latitude;
  final double longitude;
}

/// État de la session, partenaire, point de retrait et cartes à utiliser.
class LivrasSessionInfo {
  const LivrasSessionInfo({
    required this.status,
    required this.mode,
    required this.expiresAt,
    required this.partner,
    required this.pickup,
    required this.tilesUrl,
    required this.tilesAttribution,
    required this.restartUrl,
  });

  factory LivrasSessionInfo.fromJson(Map<String, dynamic> j) {
    final tiles = (j['tiles'] as Map?)?.cast<String, dynamic>() ?? const {};
    return LivrasSessionInfo(
      status: LivrasSessionStatus.values.firstWhere((s) => s.name == j['status'], orElse: () => LivrasSessionStatus.expired),
      mode: j['mode'] as String? ?? 'embedded',
      expiresAt: DateTime.tryParse(j['expires_at'] as String? ?? ''),
      partner: LivrasPartner.fromJson((j['partner'] as Map).cast<String, dynamic>()),
      pickup: LivrasPickup.fromJson((j['pickup'] as Map).cast<String, dynamic>()),
      // Par défaut, les cartes Livras (jamais les serveurs publics d'OpenStreetMap).
      tilesUrl: tiles['url'] as String? ?? 'https://business.livras.ci/cartes/standard/{z}/{x}/{y}{r}.png',
      tilesAttribution: tiles['attribution'] as String? ?? '© OpenMapTiles © les contributeurs d’OpenStreetMap',
      restartUrl: j['restart_url'] as String?,
    );
  }

  final LivrasSessionStatus status;
  final String mode;
  final DateTime? expiresAt;
  final LivrasPartner partner;
  final LivrasPickup pickup;
  final String tilesUrl;
  final String tilesAttribution;
  final String? restartUrl;
}

/// Un lieu proposé par Livras. [placeRef] est opaque et signé : l'app ne renvoie jamais
/// de coordonnées tapées à la main comme adresse.
class LivrasPlace {
  const LivrasPlace({
    required this.placeRef,
    required this.label,
    required this.secondary,
    required this.commune,
    required this.latitude,
    required this.longitude,
    required this.distanceM,
    required this.inZone,
  });

  factory LivrasPlace.fromJson(Map<String, dynamic> j) => LivrasPlace(
    placeRef: j['place_ref'] as String,
    label: j['label'] as String,
    secondary: j['secondary'] as String? ?? '',
    commune: j['commune'] as String?,
    latitude: (j['latitude'] as num).toDouble(),
    longitude: (j['longitude'] as num).toDouble(),
    distanceM: (j['distance_m'] as num?)?.toInt() ?? 0,
    inZone: j['in_zone'] as bool? ?? false,
  );

  final String placeRef;
  final String label;
  final String secondary;
  final String? commune;
  final double latitude;
  final double longitude;
  final int distanceM;
  final bool inZone;

  /// Ce qu'on envoie à `estimate` et `confirm` : la référence, et les coordonnées en secours.
  Map<String, Object> toChoice() => {'place_ref': placeRef, 'latitude': latitude, 'longitude': longitude};
}

/// Prix, délai et trajet calculés par Livras depuis la boutique.
class LivrasEstimate {
  const LivrasEstimate({
    required this.deliveryFee,
    required this.currency,
    required this.distanceM,
    required this.durationS,
    required this.inZone,
    required this.geometry,
  });

  factory LivrasEstimate.fromJson(Map<String, dynamic> j) => LivrasEstimate(
    deliveryFee: (j['delivery_fee'] as num).toInt(),
    currency: j['currency'] as String? ?? 'XOF',
    distanceM: (j['distance_m'] as num).toInt(),
    durationS: (j['duration_s'] as num).toInt(),
    inZone: j['in_zone'] as bool? ?? false,
    geometry: [
      for (final p in (j['geometry'] as List?) ?? const [])
        if (p is List && p.length >= 2) ((p[0] as num).toDouble(), (p[1] as num).toDouble()),
    ],
  );

  final int deliveryFee;
  final String currency;
  final int distanceM;
  final int durationS;
  final bool inZone;

  /// Tracé de l'itinéraire, en (latitude, longitude).
  final List<(double, double)> geometry;
}

/// Réponse de `confirm` : une adresse de retour (mode redirect) ou le code (mode embedded).
class LivrasConfirmation {
  const LivrasConfirmation({required this.redirectUrl, required this.code, required this.state});

  factory LivrasConfirmation.fromJson(Map<String, dynamic> j) =>
      LivrasConfirmation(redirectUrl: j['redirect_url'] as String?, code: j['code'] as String?, state: j['state'] as String?);

  final String? redirectUrl;
  final String? code;
  final String? state;
}

/// Ce que l'app reçoit une fois l'adresse confirmée. Elle l'envoie à SON serveur,
/// qui l'échange avec sa clé secrète (`POST /v1/address-sessions/exchange`).
class LivrasAddressResult {
  const LivrasAddressResult({required this.code, this.state});

  /// Code de traitement `lvc_…` : 10 minutes, un seul usage.
  final String code;

  /// Valeur passée par le serveur à la création de la session, renvoyée telle quelle.
  final String? state;

  @override
  String toString() => 'LivrasAddressResult(code: ${code.substring(0, code.length.clamp(0, 6))}…, state: $state)';
}

/// Une position GPS fournie par l'app (par exemple avec le paquet geolocator).
class LivrasPosition {
  const LivrasPosition(this.latitude, this.longitude);
  final double latitude;
  final double longitude;
}

const livrasGreen = Color(0xFF07DD84);
const livrasInk = Color(0xFF0F172A);

Color? parseHexColor(String? hex) {
  if (hex == null) return null;
  final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(hex.trim());
  if (m == null) return null;
  return Color(0xFF000000 | int.parse(m.group(1)!, radix: 16));
}
