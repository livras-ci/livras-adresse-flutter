import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Faux serveur Livras pour les tests : routes du sélecteur et tuiles de carte.
class FakeLivras {
  FakeLivras({this.status = 'open', this.inZone = true, this.redirect = false, this.places = true});

  String status;
  bool inZone;
  bool redirect;
  bool places;
  final calls = <http.BaseRequest>[];
  final bodies = <String>[];

  static const token = 'ast_test_0123456789abcdef';

  static final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  );

  Map<String, Object?> get place => {
    'place_ref': 'plc_sainte_cecile',
    'label': inZone ? 'Pharmacie Sainte-Cécile' : 'Plage d’Assinie',
    'secondary': inZone ? 'Riviera Bonoumin, Cocody' : 'Assinie-Mafia',
    'commune': inZone ? 'Cocody' : null,
    'latitude': 5.3712,
    'longitude': -3.9581,
    'distance_m': 6800,
    'in_zone': inZone,
  };

  MockClient get client => MockClient((req) async {
    calls.add(req);
    bodies.add(req.body);
    if (req.url.host == 'tiles.test') {
      return http.Response.bytes(_png, 200, headers: {'content-type': 'image/png'});
    }
    http.Response ok(Object? body) =>
        http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json; charset=utf-8'});
    if (req.headers['Authorization'] != 'Session $token') {
      return http.Response(
        jsonEncode({
          'error': {'code': 'SESSION_EXPIRED', 'message': 'expiré'},
        }),
        401,
      );
    }
    final path = req.url.path.replaceFirst('/v1/address-sessions/current', '');
    switch ((req.method, path)) {
      case ('GET', ''):
        return ok({
          'status': status,
          'mode': redirect ? 'redirect' : 'embedded',
          'expires_at': '2026-11-13T15:45:00Z',
          'partner': {'name': 'Akwaba Market', 'initials': 'AM', 'logo_url': null, 'color': '#F97316', 'on_color': '#0F172A'},
          'pickup': {'name': 'Kady Fashion', 'address': 'Cocody Angré 8e tranche', 'latitude': 5.3946, 'longitude': -3.9897},
          'tiles': {'url': 'https://tiles.test/{z}/{x}/{y}.png', 'attribution': '© les contributeurs d’OpenStreetMap'},
          'restart_url': null,
        });
      case ('GET', '/places'):
        return ok(places ? [place] : []);
      case ('GET', '/reverse'):
        return ok(place);
      case ('POST', '/estimate'):
        return ok({
          'delivery_fee': 2000,
          'currency': 'XOF',
          'distance_m': 6800,
          'duration_s': 1380,
          'in_zone': inZone,
          'geometry': [
            [5.3946, -3.9897],
            [5.3712, -3.9581],
          ],
        });
      case ('POST', '/confirm'):
        if (!inZone) {
          return http.Response(
            jsonEncode({
              'error': {'code': 'OUT_OF_ZONE', 'message': 'hors zone'},
            }),
            422,
          );
        }
        return ok(
          redirect
              ? {'redirect_url': 'akwaba://livras-retour?code=lvc_A85G26MQNAK6Y7&state=panier-1048', 'code': null, 'state': null}
              : {'redirect_url': null, 'code': 'lvc_A85G26MQNAK6Y7', 'state': 'panier-1048'},
        );
    }
    return http.Response(
      jsonEncode({
        'error': {'code': 'NOT_FOUND', 'message': 'Route inconnue.'},
      }),
      404,
    );
  });
}
