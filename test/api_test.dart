import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:livras_adresse/livras_adresse.dart';

import 'fake_livras.dart';

void main() {
  test('refuse une clé secrète ou un jeton mal formé', () {
    expect(() => LivrasPickerApi(sessionToken: 'livras_live_sk_abcdef'), throwsArgumentError);
    expect(() => LivrasPickerApi(sessionToken: 'livras_test_sk_abcdef'), throwsArgumentError);
    expect(() => LivrasPickerApi(sessionToken: 'pk_123'), throwsArgumentError);
  });

  test('appelle Livras avec le seul jeton court, et lit les lieux', () async {
    final fake = FakeLivras();
    final api = LivrasPickerApi(sessionToken: FakeLivras.token, baseUrl: 'https://api.test/', client: fake.client);
    final list = await api.places('pharmacie été');
    expect(list.single.label, 'Pharmacie Sainte-Cécile');
    expect(list.single.inZone, isTrue);
    final req = fake.calls.single;
    expect(req.url.toString(), 'https://api.test/v1/address-sessions/current/places?q=pharmacie+%C3%A9t%C3%A9');
    expect(req.headers['Authorization'], 'Session ${FakeLivras.token}');
  });

  test('envoie la référence du lieu, jamais un prix', () async {
    final fake = FakeLivras();
    final api = LivrasPickerApi(sessionToken: FakeLivras.token, baseUrl: 'https://api.test', client: fake.client);
    final place = (await api.places('pharmacie')).single;
    final e = await api.estimate(place);
    expect(e.deliveryFee, 2000);
    expect(e.geometry, hasLength(2));
    final sent = jsonDecode(fake.bodies.last) as Map;
    expect(sent.keys, unorderedEquals(['place_ref', 'latitude', 'longitude']));
  });

  test('traduit les erreurs en messages simples', () async {
    final limited = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'error': {'code': 'SEARCH_LIMIT_REACHED', 'message': 'Too many'},
        }),
        429,
      ),
    );
    final api = LivrasPickerApi(sessionToken: FakeLivras.token, client: limited);
    await expectLater(
      api.places('abc'),
      throwsA(
        isA<LivrasPickerException>()
            .having((e) => e.status, 'status', 429)
            .having((e) => e.message, 'message', startsWith('Trop de recherches.')),
      ),
    );

    final offline = MockClient((_) async => throw http.ClientException('coupé'));
    await expectLater(
      LivrasPickerApi(sessionToken: FakeLivras.token, client: offline).info(),
      throwsA(isA<LivrasPickerException>().having((e) => e.code, 'code', 'NETWORK').having((e) => e.status, 'status', 0)),
    );
  });

  test('lit une session expirée sans erreur', () async {
    final fake = FakeLivras(status: 'expired');
    final info = await LivrasPickerApi(sessionToken: FakeLivras.token, client: fake.client).info();
    expect(info.status, LivrasSessionStatus.expired);
    expect(info.partner.name, 'Akwaba Market');
    expect(info.partner.color.toARGB32(), 0xFFF97316);
  });
}
