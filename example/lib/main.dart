import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:livras_adresse/livras_adresse.dart';

/// Le serveur DE LA BOUTIQUE (le vôtre). Lui seul garde la clé secrète Livras :
/// il crée la session et échange le code. Ici, `tool/demo_server.ts`.
const _shopServer = String.fromEnvironment('SHOP_SERVER');

/// L'API Livras. En production, laissez la valeur par défaut du paquet.
const _livrasApi = String.fromEnvironment('LIVRAS_API', defaultValue: 'http://localhost:4300');

Uri _shop(String path) => (_shopServer.isEmpty ? Uri.base : Uri.parse(_shopServer)).resolve(path);

const _orange = Color(0xFFF97316);
const _cart = [('Robe wax, taille M', 24500), ('Foulard assorti', 3500)];

void main() => runApp(const AkwabaApp());

class AkwabaApp extends StatelessWidget {
  const AkwabaApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Akwaba Market',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorSchemeSeed: _orange, scaffoldBackgroundColor: const Color(0xFFF7F7F5)),
    home: const CheckoutPage(),
  );
}

class CheckoutPage extends StatefulWidget {
  const CheckoutPage({super.key});

  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  Map<String, dynamic>? _delivery;
  bool _loading = false;
  String? _error;

  Future<Map<String, dynamic>> _post(String path, Map<String, Object> body) async {
    final res = await http.post(_shop(path), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body));
    if (res.statusCode != 200) throw Exception(res.body);
    return (jsonDecode(utf8.decode(res.bodyBytes)) as Map).cast<String, dynamic>();
  }

  Future<void> _chooseAddress() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // 1. Votre serveur crée la session et ne renvoie que le jeton court.
      final session = await _post('/api/livras/session', {});
      if (!mounted) return;
      setState(() => _loading = false);
      // 2. Le client choisit son lieu dans le sélecteur Livras.
      final result = await LivrasAddressPicker.show(
        context,
        sessionToken: session['session_token'] as String,
        baseUrl: _livrasApi,
        locate: _locate,
      );
      if (result == null || !mounted) return;
      // 3. Votre serveur échange le code et garde le lieu (location_id) pour la commande.
      setState(() => _loading = true);
      final delivery = await _post('/api/livras/exchange', {'code': result.code});
      if (!mounted) return;
      setState(() {
        _delivery = delivery;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'La livraison ne répond pas pour le moment. Réessayez.';
      });
    }
  }

  /// « Ma position » : facultatif. Ici avec le paquet geolocator.
  static Future<LivrasPosition?> _locate() async {
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return null;
    final p = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)),
    );
    return LivrasPosition(p.latitude, p.longitude);
  }

  String _f(num n) => '${n.toInt().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ')} F';

  @override
  Widget build(BuildContext context) {
    final items = _cart.fold<int>(0, (s, i) => s + i.$2);
    final fee = (_delivery?['delivery_fee'] as num?)?.toInt();
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: _orange, borderRadius: BorderRadius.circular(10)),
              child: const Text('AM', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
            ),
            const SizedBox(width: 12),
            const Text('Akwaba Market', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _Box(
            children: [
              const Text('Votre panier', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              for (final (name, price) in _cart) _Line(name, _f(price)),
              _Line('Livraison (Livras)', fee == null ? 'choisissez l’adresse' : _f(fee), muted: fee == null),
              _Line('Total', _f(items + (fee ?? 0)), bold: true),
            ],
          ),
          const SizedBox(height: 16),
          _Box(
            children: [
              const Text('Livraison', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              if (_delivery == null)
                const Text('Indiquez où livrer : le prix est calculé par Livras.', style: TextStyle(color: Color(0xFF6B7280)))
              else ...[
                Text(_delivery!['label'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(_delivery!['formatted_address'] as String, style: const TextStyle(color: Color(0xFF6B7280))),
              ],
              if (_error != null) Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C))),
              OutlinedButton(
                onPressed: _loading ? null : _chooseAddress,
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: Text(
                  _loading ? 'Un instant…' : (_delivery == null ? 'Choisir l’adresse de livraison' : 'Changer l’adresse'),
                ),
              ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: FilledButton(
          onPressed: _delivery == null ? null : () {},
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: const Color(0xFF111827)),
          child: Text('Payer ${_f(items + (fee ?? 0))}'),
        ),
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFFE5E7EB)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 10), children[i]],
      ],
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value, {this.bold = false, this.muted = false});
  final String label;
  final String value;
  final bool bold;
  final bool muted;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label, style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w400))),
      Text(
        value,
        style: TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w600, color: muted ? const Color(0xFF6B7280) : null),
      ),
    ],
  );
}
