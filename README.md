# livras_adresse

Le sélecteur d'adresse de livraison Livras, pour les apps Flutter des boutiques et marketplaces partenaires. C'est le même sélecteur que le composant web `<livras-adresse>` et la page hébergée par Livras, en natif : mêmes écrans, mêmes textes, mêmes règles.

- Le client répond à **une seule question : « Où livrer ? »**. Il cherche une adresse, utilise sa position ou touche la carte.
- L'adresse de la boutique est **fixée** par le partenaire et toujours envoyée.
- Le prix, le délai et le trajet sont **calculés par Livras**. L'app ne peut ni les envoyer ni les modifier.
- Le paiement se fait **en ligne, par Wave, via Livras**, jamais en espèces : c'est la règle pour tous les canaux partenaires.
- La couleur et le logo du partenaire sont appliqués, avec une lisibilité vérifiée par Livras. La mise en page, la police et la mention « Livraison par Livras » restent fixes.

![Recherche, adresse choisie, hors zone, confirmée](docs/captures/3_choisi.png)

## Comment ça marche

```text
App Flutter ──► VOTRE serveur ── POST /v1/address-sessions (clé secrète) ──► Livras
            ◄── jeton court ast_… (15 minutes)
App Flutter ── LivrasAddressPicker.show(sessionToken) ──► Livras (recherche, carte, prix)
            ◄── code lvc_… (10 minutes, un seul usage)
App Flutter ──► VOTRE serveur ── POST /v1/address-sessions/exchange (clé secrète) ──► Livras
            ◄── location_id, adresse, prix ; puis /v1/quotes et /v1/orders
```

**La clé secrète ne va jamais dans l'app.** Le paquet refuse une clé `livras_…_sk_…` : il n'accepte que le jeton court `ast_…`. Côté serveur, utilisez `@livras/business` (Node) ou `livras/business` (PHP).

## Installation

```bash
flutter pub add livras_adresse
```

Dans le portail Livras Business (Paramètres, « Sélecteur d'adresse »), déclarez l'adresse de retour de l'app, par exemple `akwaba://livras-retour`.

## Utilisation

```dart
import 'package:livras_adresse/livras_adresse.dart';

// 1. Votre serveur crée la session et renvoie seulement le jeton court.
final token = await monServeur.creerSessionLivras();

// 2. Le client choisit son lieu.
final result = await LivrasAddressPicker.show(
  context,
  sessionToken: token,
  locate: maPosition, // facultatif : active « Ma position »
);

// 3. Votre serveur échange le code (null = fermé sans choisir, ou lien expiré).
if (result != null) await monServeur.echangerCode(result.code, result.state);
```

Côté serveur, en Node :

```ts
const session = await livras.addressSessions.create({ return_url: 'akwaba://livras-retour', state: panierId, mode: 'embedded' });
res.json({ session_token: session.session_token });
// … puis, au retour :
const place = await livras.addressSessions.exchange(code); // place.location_id, place.estimate.delivery_fee
```

### « Ma position »

Le paquet n'impose aucune permission. Pour proposer « Ma position », passez une fonction `locate` qui renvoie une `LivrasPosition`, par exemple avec [geolocator](https://pub.dev/packages/geolocator) (voir `example/lib/main.dart`). Sans elle, seul « Choisir sur la carte » est proposé.

### Dans votre propre écran

`LivrasAddressPicker(sessionToken:, onConfirmed:, onClose:)` est un widget plein écran, avec son propre `Scaffold`. Placez-le comme une page, pas dans le corps d'un autre `Scaffold`.

## Ce que le client voit

| Situation | Écran |
|---|---|
| Recherche | « Encore quelques lettres… », puis les lieux proposés d'abord autour de la boutique, avec la distance |
| Aucun résultat | Conseil (« un repère proche ») et « Placer l'épingle sur la carte » |
| Lieu choisi | Épingle et trajet sur la carte, prix, délai, distance ; « Touchez la carte pour l'ajuster » |
| Hors zone | Message rouge, bouton inactif, « Chercher une autre adresse » |
| Lien expiré | « Ce lien a expiré » et « Revenir sur *nom de la boutique* » (l'app crée une nouvelle session) |
| Pas de réseau | « Le sélecteur ne répond pas » et « Réessayer » |
| Confirmé | « Adresse confirmée », prix, puis retour automatique à l'app |

Règles d'écran suivies : le clavier se ferme dès qu'on touche un bouton, un lieu ou hors du champ ; pendant la saisie, l'en-tête se resserre pour garder les propositions visibles ; le bouton reste tout en bas, au-dessus de la zone sûre ; les messages s'affichent en haut, en vert ou en rouge. Tout est vérifié en 360×640 et 412×915, avec un texte normal et agrandi (×1,3).

## Essayer en local

Avec la démonstration `livras-adresse` (serveur Livras sur le port 4300) :

```bash
cd ../livras-adresse && DEMO_EXTRA_SITES=http://localhost:4302 node server/start.ts
cd example && flutter build web --no-web-resources-cdn && node tool/demo_server.ts
# puis ouvrir http://localhost:4302
```

`tool/demo_server.ts` joue le rôle du serveur de la boutique, avec le paquet Node `@livras/business`. Sur un téléphone, ajoutez `--dart-define=SHOP_SERVER=http://<ip-du-mac>:4302 --dart-define=LIVRAS_API=http://<ip-du-mac>:4300`.

## Tests

```bash
flutter test
```

20 tests : appels au serveur (jeton seul, jamais de prix envoyé, messages d'erreur), parcours complet, mode redirection, hors zone, aucun résultat, « Ma position », lien expiré, clavier, et la mise en page sur 2 tailles de téléphone × 2 tailles de texte × 2 zones sûres. Les tests chargent la vraie police Poppins pour mesurer comme sur un téléphone.

## Licence

Code : licence MIT, © Livras Company (voir `LICENSE`). Police Poppins : SIL Open Font License (voir `fonts/OFL.txt`). Les cartes sont celles de Livras, avec la mention « © OpenMapTiles © les contributeurs d’OpenStreetMap ».
