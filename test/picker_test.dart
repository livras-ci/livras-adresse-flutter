import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livras_adresse/livras_adresse.dart';

import 'fake_livras.dart';

const _nb = ' ';

class _Run {
  LivrasAddressResult? result;
  var closed = 0;
}

Future<_Run> _pump(
  WidgetTester tester,
  FakeLivras fake, {
  Size size = const Size(412, 915),
  double textScale = 1,
  double safeBottom = 0,
  LivrasLocate? locate,
}) async {
  const dpr = 3.0;
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = size * dpr;
  tester.view.padding = FakeViewPadding(top: 24 * dpr, bottom: safeBottom * dpr);
  addTearDown(tester.view.reset);
  final run = _Run();
  await tester.pumpWidget(
    MaterialApp(
      builder:
          (context, child) =>
              MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)), child: child!),
      home: LivrasAddressPicker(
        sessionToken: FakeLivras.token,
        baseUrl: 'https://api.test',
        httpClient: fake.client,
        locate: locate,
        onConfirmed: (r) => run.result = r,
        onClose: () => run.closed++,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return run;
}

Future<void> _search(WidgetTester tester, String q) async {
  await tester.tap(find.byType(TextField));
  await tester.pump();
  await tester.enterText(find.byType(TextField), q);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}

Future<void> _choose(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.pump();
  await tester.tap(find.text(label));
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// Le bouton d'action est tout en bas : hauteur − max(16, zone sûre).
void _expectCtaAtBottom(WidgetTester tester, Size size, double safeBottom) {
  final cta = tester.getRect(find.byKey(const ValueKey('livras-cta')));
  expect(cta.bottom, moreOrLessEquals(size.height - math.max(16, safeBottom), epsilon: 0.5));
}

void main() {
  testWidgets('parcours complet : chercher, choisir, voir le prix Livras, confirmer', (tester) async {
    final fake = FakeLivras();
    final run = await _pump(tester, fake);

    expect(find.text('Akwaba Market'), findsOneWidget);
    expect(find.text('Adresse de livraison'), findsOneWidget);
    expect(find.text('Kady Fashion · Cocody Angré 8e tranche'), findsOneWidget);
    expect(find.text('Ma position'), findsNothing, reason: 'sans rappel de position, pas de bouton');

    await _search(tester, 'ph');
    expect(find.text('Encore quelques lettres…'), findsOneWidget);
    await _search(tester, 'pharmacie');
    expect(find.text('Proposés d’abord autour de la boutique.'), findsOneWidget);
    expect(find.text('à 6,8${_nb}km'), findsOneWidget);

    await _choose(tester, 'Pharmacie Sainte-Cécile');
    expect(tester.testTextInput.hasAnyClients, isFalse, reason: 'le clavier se ferme au choix');
    expect(find.text('2${_nb}000${_nb}F'), findsOneWidget);
    expect(find.text('23${_nb}min'), findsOneWidget);
    expect(find.text('Prix calculé par Livras depuis la boutique.'), findsOneWidget);
    _expectCtaAtBottom(tester, const Size(412, 915), 0);

    await tester.tap(find.text('Confirmer cette adresse'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Adresse confirmée'), findsOneWidget);
    expect(find.textContaining('Livraison 2${_nb}000${_nb}F, environ 23${_nb}min.'), findsOneWidget);
    expect(run.result, isNull, reason: 'le client voit la confirmation avant le retour');
    await tester.pump(const Duration(milliseconds: 1300));
    expect(run.result?.code, 'lvc_A85G26MQNAK6Y7');
    expect(run.result?.state, 'panier-1048');
  });

  testWidgets('mode redirection (schéma de l’app) : le code est lu dans l’adresse de retour', (tester) async {
    final run = await _pump(tester, FakeLivras(redirect: true));
    await _search(tester, 'pharmacie');
    await _choose(tester, 'Pharmacie Sainte-Cécile');
    await tester.tap(find.text('Confirmer cette adresse'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1300));
    expect(run.result?.code, 'lvc_A85G26MQNAK6Y7');
    expect(run.result?.state, 'panier-1048');
  });

  testWidgets('hors zone : message rouge, bouton inactif, on peut chercher ailleurs', (tester) async {
    final fake = FakeLivras(inZone: false);
    await _pump(tester, fake);
    await _search(tester, 'assinie');
    expect(find.text('hors zone'), findsOneWidget);
    await _choose(tester, 'Plage d’Assinie');
    expect(find.textContaining('Livras ne livre pas encore ici.'), findsOneWidget);
    await tester.tap(find.text('Confirmer cette adresse'));
    await tester.pump();
    expect(fake.calls.where((c) => c.url.path.endsWith('/confirm')), isEmpty);
    await tester.tap(find.text('Chercher une autre adresse'));
    await tester.pump();
    expect(find.text('Où livrer ?'), findsOneWidget);
  });

  testWidgets('aucun résultat : conseil et épingle sur la carte', (tester) async {
    await _pump(tester, FakeLivras(places: false));
    await _search(tester, 'zzzz');
    expect(find.textContaining('Aucun lieu trouvé pour « zzzz ».'), findsOneWidget);
    await tester.tap(find.text('Placer l’épingle sur la carte'));
    await tester.pump();
    expect(find.text('Touchez la carte à l’endroit de la livraison'), findsOneWidget);
  });

  testWidgets('« Ma position » place le lieu ; position refusée = message rouge', (tester) async {
    LivrasPosition? next = const LivrasPosition(5.37, -3.95);
    final fake = FakeLivras();
    await _pump(tester, fake, locate: () async => next);
    await tester.tap(find.text('Ma position'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(fake.calls.any((c) => c.url.path.endsWith('/reverse')), isTrue);
    expect(find.text('Pharmacie Sainte-Cécile'), findsOneWidget);
    expect(find.text('Lieu placé. Touchez la carte pour l’ajuster.'), findsOneWidget);

    await tester.tap(find.text('Modifier'));
    await tester.pump();
    next = null;
    await tester.tap(find.text('Ma position'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Position non disponible'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('lien expiré : on le dit simplement et on revient au marchand', (tester) async {
    final run = await _pump(tester, FakeLivras(status: 'expired'));
    expect(find.text('Ce lien a expiré'), findsOneWidget);
    await tester.tap(find.text('Revenir sur Akwaba Market'));
    expect(run.closed, 1);
    _expectCtaAtBottom(tester, const Size(412, 915), 0);
  });

  testWidgets('pendant la saisie, la première proposition reste visible au-dessus du clavier', (tester) async {
    await _pump(tester, FakeLivras(), size: const Size(360, 640), textScale: 1.3, locate: () async => null);
    await _search(tester, 'pharmacie');
    tester.view.viewInsets = const FakeViewPadding(bottom: 280 * 3.0);
    await tester.pump();
    expect(find.byKey(const ValueKey('livras-cta')), findsNothing);
    expect(find.text('Ma position'), findsNothing);
    expect(find.text('Adresse de livraison'), findsNothing);
    expect(tester.takeException(), isNull);
    final field = tester.getRect(find.byType(TextField));
    final first = tester.getRect(find.text('Pharmacie Sainte-Cécile'));
    expect(field.top, greaterThan(0));
    expect(first.bottom, lessThanOrEqualTo(640 - 280), reason: 'visible sans faire défiler');
    tester.view.resetViewInsets();
    await tester.pump();
    expect(find.byKey(const ValueKey('livras-cta')), findsOneWidget);
  });

  group('mise en page sans débordement', () {
    for (final size in const [Size(360, 640), Size(412, 915)]) {
      for (final scale in const [1.0, 1.3]) {
        for (final safe in const [0.0, 34.0]) {
          testWidgets('${size.width.toInt()}×${size.height.toInt()}, texte ×$scale, bas $safe', (tester) async {
            await _pump(tester, FakeLivras(), size: size, textScale: scale, safeBottom: safe, locate: () async => null);
            expect(tester.takeException(), isNull);
            _expectCtaAtBottom(tester, size, safe);

            await _search(tester, 'pharmacie');
            expect(tester.takeException(), isNull);

            await _choose(tester, 'Pharmacie Sainte-Cécile');
            expect(tester.takeException(), isNull);
            _expectCtaAtBottom(tester, size, safe);
            // Le prix se lit en entier au-dessus du bouton, sans que le client ait à faire défiler.
            await tester.pump(const Duration(milliseconds: 300));
            final price = tester.getRect(find.text('Prix calculé par Livras depuis la boutique.'));
            final cta = tester.getRect(find.byKey(const ValueKey('livras-cta')));
            expect(price.bottom, lessThanOrEqualTo(cta.top));
          });
        }
      }
    }
  });
}
