import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'models.dart';

/// Couleurs fixes du sélecteur (les mêmes que le composant web). Seules la couleur
/// du partenaire et son texte changent.
abstract final class Palette {
  static const ink = livrasInk;
  static const muted = Color(0xFF5B6B7F);
  static const line = Color(0xFFD3DCD8);
  static const soft = Color(0xFFF0F4F2);
  static const red = Color(0xFFB91C1C);
  static const redSoft = Color(0xFFFEE2E2);
  static const green = livrasGreen;
  static const placeholder = Color(0xFF8A98A6);
  static const mapBackground = Color(0xFFEEF2EC);
}

const kFont = 'packages/livras_adresse/Poppins';

TextStyle poppins(double size, {FontWeight weight = FontWeight.w400, Color color = Palette.ink, double height = 1.5}) =>
    TextStyle(fontFamily: kFont, fontSize: size, fontWeight: weight, color: color, height: height);

/// Icônes au trait, identiques à celles du composant web.
const _icons = <String, String>{
  'search': '<circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/>',
  'x': '<path d="M6 6l12 12M18 6 6 18"/>',
  'gps': '<circle cx="12" cy="12" r="3"/><circle cx="12" cy="12" r="8"/><path d="M12 2v3M12 19v3M2 12h3M19 12h3"/>',
  'pin': '<path d="M12 21s-7-6.2-7-11.5A7 7 0 0 1 19 9.5C19 14.8 12 21 12 21z"/><circle cx="12" cy="9.5" r="2.5"/>',
  'store':
      '<path d="M4 9 5.5 4h13L20 9"/><path d="M4 9a2.7 2.7 0 0 0 5.3 0 2.7 2.7 0 0 0 5.4 0 2.7 2.7 0 0 0 5.3 0"/><path d="M5 11v9h14v-9"/>',
  'lock': '<rect x="4" y="11" width="16" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
  'check': '<path d="m5 12 5 5L20 7"/>',
  'alert':
      '<path d="M12 9v4M12 17h.01"/><path d="M10.3 3.9 2.4 18a2 2 0 0 0 1.7 3h15.8a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z"/>',
  'clock': '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
};

class LineIcon extends StatelessWidget {
  const LineIcon(this.name, {super.key, this.size = 18, this.color});

  final String name;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? DefaultTextStyle.of(context).style.color ?? Palette.ink;
    return ExcludeSemantics(
      child: SvgPicture.string(
        '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" '
        'stroke-linecap="round" stroke-linejoin="round">${_icons[name]}</svg>',
        width: size,
        height: size,
        theme: SvgTheme(currentColor: c),
      ),
    );
  }
}

/// Épingle du lieu de livraison : couleur du partenaire, rouge si hors zone.
class DropPin extends StatelessWidget {
  const DropPin({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final hex = '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    return SvgPicture.string(
      '<svg width="30" height="40" viewBox="0 0 30 40"><path d="M15 39C6 27 2 21 2 14a13 13 0 0 1 26 0c0 7-4 13-13 25z" '
      'fill="$hex" stroke="#fff" stroke-width="2"/><circle cx="15" cy="14" r="5" fill="#fff"/></svg>',
      width: 30,
      height: 40,
    );
  }
}

class ShopMarker extends StatelessWidget {
  const ShopMarker({super.key});

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Palette.ink,
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: Colors.white, width: 2),
      boxShadow: const [BoxShadow(color: Color(0x4D000000), blurRadius: 6, offset: Offset(0, 2))],
    ),
    alignment: Alignment.center,
    child: const LineIcon('store', size: 15, color: Colors.white),
  );
}

/// Montants et durées : espaces insécables, pour ne jamais couper « 2 000 F » en deux.
String fcfa(int n) => '${n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ')} F';
String km(int m) => '${(m / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
String minutes(int s) => '${(s / 60).round().clamp(1, 1 << 30)} min';

/// Le message standard Livras : en haut, vert ou rouge, une seule carte.
class MessageCard extends StatelessWidget {
  const MessageCard({super.key, required this.text, required this.ok, this.onTap});

  final String text;
  final bool ok;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fg = ok ? Palette.ink : Colors.white;
    return Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        color: ok ? Palette.green : Palette.red,
        borderRadius: BorderRadius.circular(12),
        elevation: 6,
        shadowColor: const Color(0x330F172A),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                LineIcon(ok ? 'check' : 'alert', size: 16, color: fg),
                const SizedBox(width: 8),
                Expanded(child: Text(text, style: poppins(13, weight: FontWeight.w600, color: fg, height: 1.35))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Bandes grises qui patientent pendant le chargement.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key});

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else if (!_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Chargement',
    child: FadeTransition(
      opacity: Tween(begin: 0.45, end: 1.0).animate(_c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final w in const [0.7, 0.92, 0.6]) ...[
            FractionallySizedBox(
              widthFactor: w,
              child: Container(
                height: 14,
                decoration: BoxDecoration(color: const Color(0xFFE4EBE7), borderRadius: BorderRadius.circular(7)),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ],
      ),
    ),
  );
}
