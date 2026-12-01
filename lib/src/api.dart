import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Messages simples pour le client final, sans mot technique (les mêmes que le composant web).
const _friendly = <String, String>{
  'NETWORK': 'La connexion a échoué. Vérifiez votre réseau puis réessayez.',
  'SESSION_EXPIRED': 'Ce lien a expiré.',
  'SEARCH_LIMIT_REACHED': 'Trop de recherches. Placez l’épingle sur la carte ou recommencez depuis l’app.',
  'OUT_OF_ZONE': 'Livras ne livre pas encore ici. Choisissez un lieu dans la zone couverte.',
  'SESSION_CLOSED': 'Cette adresse est déjà confirmée.',
};

/// Erreur du sélecteur, avec un message déjà lisible par le client.
class LivrasPickerException implements Exception {
  LivrasPickerException(this.status, this.code, String message) : message = _friendly[code] ?? message;

  /// Statut HTTP (0 si la connexion a échoué).
  final int status;

  /// Code stable : `SESSION_EXPIRED`, `OUT_OF_ZONE`, `SEARCH_LIMIT_REACHED`…
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Appels du sélecteur vers Livras, avec le seul jeton court de la session (`ast_…`).
///
/// La clé secrète du partenaire ne doit jamais se trouver dans une app :
/// c'est le serveur du partenaire qui crée la session et échange le code.
class LivrasPickerApi {
  LivrasPickerApi({
    required String sessionToken,
    String baseUrl = defaultBaseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _token = sessionToken.trim(),
       _base = baseUrl.replaceAll(RegExp(r'/+$'), ''),
       _client = client ?? http.Client(),
       _ownsClient = client == null {
    if (RegExp(r'^livras_(live|test)_sk_').hasMatch(_token)) {
      throw ArgumentError(
        'Une clé secrète Livras ne doit jamais être mise dans une app. '
        'Créez la session sur votre serveur et passez ici le jeton « ast_… ».',
      );
    }
    if (!_token.startsWith('ast_')) {
      throw ArgumentError('Jeton de session attendu (« ast_… »), créé par votre serveur.');
    }
  }

  static const defaultBaseUrl = 'https://api.livras.online';

  final String _token;
  final String _base;
  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;

  Future<dynamic> _call(String path, {String method = 'GET', Map<String, Object>? body}) async {
    final uri = Uri.parse('$_base/v1/address-sessions/current$path');
    final headers = {
      'Authorization': 'Session $_token',
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
    };
    final http.Response res;
    try {
      res = await (method == 'POST'
              ? _client.post(uri, headers: headers, body: jsonEncode(body))
              : _client.get(uri, headers: headers))
          .timeout(timeout);
    } on TimeoutException {
      throw LivrasPickerException(0, 'NETWORK', _friendly['NETWORK']!);
    } on http.ClientException {
      throw LivrasPickerException(0, 'NETWORK', _friendly['NETWORK']!);
    }
    dynamic data;
    try {
      data = res.body.isEmpty ? null : jsonDecode(utf8.decode(res.bodyBytes));
    } on FormatException {
      data = null;
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final err = data is Map ? data['error'] : null;
      throw LivrasPickerException(
        res.statusCode,
        err is Map ? (err['code'] as String? ?? 'UNKNOWN') : 'UNKNOWN',
        err is Map ? (err['message'] as String? ?? 'Une erreur est survenue. Réessayez.') : 'Une erreur est survenue. Réessayez.',
      );
    }
    return data;
  }

  /// Partenaire, couleurs, point de retrait, cartes, état de la session (même expirée).
  Future<LivrasSessionInfo> info() async => LivrasSessionInfo.fromJson((await _call('') as Map).cast<String, dynamic>());

  /// Propositions d'adresses, d'abord autour de la boutique (3 caractères au moins).
  Future<List<LivrasPlace>> places(String q) async {
    final list = await _call('/places?q=${Uri.encodeQueryComponent(q)}') as List;
    return [for (final p in list) LivrasPlace.fromJson((p as Map).cast<String, dynamic>())];
  }

  /// Adresse d'un point touché sur la carte, ou de « Ma position ».
  Future<LivrasPlace> reverse(double latitude, double longitude) async =>
      LivrasPlace.fromJson((await _call('/reverse?lat=$latitude&lng=$longitude') as Map).cast<String, dynamic>());

  /// Prix, délai et trajet calculés par Livras. Le prix ne vient jamais de l'app.
  Future<LivrasEstimate> estimate(LivrasPlace place) async =>
      LivrasEstimate.fromJson((await _call('/estimate', method: 'POST', body: place.toChoice()) as Map).cast<String, dynamic>());

  /// Confirme le lieu. Livras recalcule tout, ferme la session et remet le code de traitement.
  Future<LivrasConfirmation> confirm(LivrasPlace place) async => LivrasConfirmation.fromJson(
    (await _call('/confirm', method: 'POST', body: place.toChoice()) as Map).cast<String, dynamic>(),
  );

  void close() {
    if (_ownsClient) _client.close();
  }
}
