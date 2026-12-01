import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'api.dart';
import 'models.dart';
import 'ui.dart';

/// Donne la position du téléphone (par exemple avec le paquet geolocator), ou `null`.
typedef LivrasLocate = Future<LivrasPosition?> Function();

/// Le sélecteur d'adresse Livras, en plein écran.
///
/// Une seule question : « Où livrer ? ». Le point de retrait est fixé par la boutique,
/// le prix vient de Livras, le bouton reste en bas. À la confirmation, l'app reçoit un
/// [LivrasAddressResult] qu'elle envoie à son serveur pour l'échange.
class LivrasAddressPicker extends StatefulWidget {
  const LivrasAddressPicker({
    super.key,
    required this.sessionToken,
    required this.onConfirmed,
    this.onClose,
    this.locate,
    this.baseUrl = LivrasPickerApi.defaultBaseUrl,
    this.httpClient,
  });

  /// Jeton court `ast_…` créé par le serveur du partenaire (`POST /v1/address-sessions`).
  final String sessionToken;

  /// Appelé une fois l'adresse confirmée, avec le code de traitement.
  final ValueChanged<LivrasAddressResult> onConfirmed;

  /// Fermer sans adresse (bouton en haut, lien expiré). Sans ce rappel, pas de bouton.
  final VoidCallback? onClose;

  /// Active « Ma position ». Sans ce rappel, seul « Choisir sur la carte » est proposé.
  final LivrasLocate? locate;

  final String baseUrl;

  /// Client HTTP pour l'API et les cartes (tests, proxy d'entreprise).
  final http.Client? httpClient;

  /// Ouvre le sélecteur par-dessus l'app. Renvoie le code, ou `null` si le client
  /// ferme sans choisir ou si le lien a expiré (créez alors une nouvelle session).
  static Future<LivrasAddressResult?> show(
    BuildContext context, {
    required String sessionToken,
    LivrasLocate? locate,
    String baseUrl = LivrasPickerApi.defaultBaseUrl,
    http.Client? httpClient,
  }) {
    return Navigator.of(context).push<LivrasAddressResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder:
            (route) => LivrasAddressPicker(
              sessionToken: sessionToken,
              locate: locate,
              baseUrl: baseUrl,
              httpClient: httpClient,
              onConfirmed: (r) => Navigator.of(route).pop(r),
              onClose: () => Navigator.of(route).maybePop(),
            ),
      ),
    );
  }

  @override
  State<LivrasAddressPicker> createState() => _LivrasAddressPickerState();
}

enum _Stage { loading, ready, expired, failed, done }

/// Où en est la recherche : rien, trop court, en cours, des résultats, aucun résultat.
enum _Search { idle, short, searching, results, empty }

class _LivrasAddressPickerState extends State<LivrasAddressPicker> {
  late LivrasPickerApi _api;
  NetworkTileProvider? _tiles;
  final _map = MapController();
  final _input = TextEditingController();
  final _focus = FocusNode(debugLabel: 'livras-adresse');
  final _scroll = ScrollController();
  final _mapKey = GlobalKey();
  final _chosenKey = GlobalKey();

  _Stage _stage = _Stage.loading;
  LivrasSessionInfo? _info;
  String? _problem;

  Timer? _debounce;
  int _searchSeq = 0;
  _Search _search = _Search.idle;
  List<LivrasPlace> _results = const [];
  String _lastQuery = '';

  LivrasPlace? _chosen;
  LivrasEstimate? _estimate;
  int _chooseSeq = 0;
  bool _picking = false;
  bool _locating = false;
  bool _busy = false;
  bool _mapReady = false;
  final Set<int> _mapPointers = {};

  ({String text, bool ok})? _toast;
  Timer? _toastTimer;
  Timer? _leaveTimer;

  @override
  void initState() {
    super.initState();
    _api = _newApi();
    _focus.addListener(_rebuild);
    unawaited(_start());
  }

  LivrasPickerApi _newApi() =>
      LivrasPickerApi(sessionToken: widget.sessionToken, baseUrl: widget.baseUrl, client: widget.httpClient);

  @override
  void didUpdateWidget(LivrasAddressPicker old) {
    super.didUpdateWidget(old);
    if (old.sessionToken != widget.sessionToken || old.baseUrl != widget.baseUrl) {
      _api.close();
      _api = _newApi();
      unawaited(_start());
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _toastTimer?.cancel();
    _leaveTimer?.cancel();
    _focus.removeListener(_rebuild);
    _focus.dispose();
    _input.dispose();
    _scroll.dispose();
    _api.close();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  // ---------- Déroulé ----------

  Future<void> _start() async {
    _resetChoice();
    setState(() {
      _stage = _Stage.loading;
      _problem = null;
    });
    try {
      final info = await _api.info();
      if (!mounted) return;
      setState(() {
        _info = info;
        _stage = switch (info.status) {
          LivrasSessionStatus.open => _Stage.ready,
          LivrasSessionStatus.confirmed => _Stage.done,
          LivrasSessionStatus.expired => _Stage.expired,
        };
      });
    } on LivrasPickerException catch (e) {
      if (!mounted) return;
      setState(() {
        _stage = e.code == 'SESSION_EXPIRED' ? _Stage.expired : _Stage.failed;
        _problem = e.message;
      });
    }
  }

  void _resetChoice() {
    _debounce?.cancel();
    _searchSeq++;
    _chooseSeq++;
    _input.clear();
    _search = _Search.idle;
    _results = const [];
    _chosen = null;
    _estimate = null;
    _picking = false;
    _busy = false;
    _mapReady = false;
    _mapPointers.clear();
    _tiles = null;
  }

  void _onType(String value) {
    final q = value.trim();
    _debounce?.cancel();
    final seq = ++_searchSeq;
    setState(() {
      _picking = false;
      if (q.isEmpty) {
        _search = _Search.idle;
        _results = const [];
      } else if (q.length < 3) {
        _search = _Search.short;
      }
    });
    if (q.length < 3) return;
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      if (!mounted || seq != _searchSeq) return;
      if (_search != _Search.results) setState(() => _search = _Search.searching);
      try {
        final list = await _api.places(q);
        if (!mounted || seq != _searchSeq) return;
        setState(() {
          _results = list;
          _lastQuery = q;
          _search = list.isEmpty ? _Search.empty : _Search.results;
        });
      } on LivrasPickerException catch (e) {
        if (!mounted || seq != _searchSeq) return;
        setState(() => _search = _Search.idle);
        _handle(e);
      }
    });
  }

  void _onSubmit(String _) {
    if (_search == _Search.results && _results.isNotEmpty) {
      unawaited(_choose(_results.first));
    } else {
      _focus.unfocus();
    }
  }

  Future<void> _choose(LivrasPlace p) async {
    _focus.unfocus();
    _debounce?.cancel();
    _searchSeq++;
    final seq = ++_chooseSeq;
    setState(() {
      _chosen = p;
      _estimate = null;
      _picking = false;
      _search = _Search.idle;
      _results = const [];
    });
    _afterFrame(() {
      final pickup = _pickupPoint;
      if (pickup == null) return;
      _map.fitCamera(
        CameraFit.coordinates(
          coordinates: [pickup, LatLng(p.latitude, p.longitude)],
          padding: const EdgeInsets.all(40),
          maxZoom: 16,
        ),
      );
    });
    try {
      final e = await _api.estimate(p);
      if (!mounted || seq != _chooseSeq) return;
      setState(() => _estimate = e);
      _revealChosen();
    } on LivrasPickerException catch (e) {
      if (!mounted || seq != _chooseSeq) return;
      _handle(e);
    }
  }

  /// Petit écran : l'adresse et le prix doivent se lire en entier au-dessus du bouton.
  void _revealChosen() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _chosenKey.currentContext;
      if (!mounted || ctx == null) return;
      unawaited(
        Scrollable.ensureVisible(
          ctx,
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ),
      );
    });
  }

  /// Repartir de la boutique : la recherche revient, l'épingle se posera près d'elle.
  void _clear() {
    _focus.unfocus();
    _debounce?.cancel();
    _searchSeq++;
    _chooseSeq++;
    _input.clear();
    setState(() {
      _chosen = null;
      _estimate = null;
      _picking = false;
      _search = _Search.idle;
      _results = const [];
    });
    _afterFrame(() {
      final pickup = _pickupPoint;
      if (pickup != null) _map.move(pickup, 14);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _togglePick() {
    final on = !_picking;
    if (on) {
      _input.clear();
      _debounce?.cancel();
      _searchSeq++;
    }
    setState(() {
      _picking = on;
      if (on) {
        _search = _Search.idle;
        _results = const [];
      }
    });
    if (on) {
      _afterFrame(() {
        final ctx = _mapKey.currentContext;
        if (ctx != null) unawaited(Scrollable.ensureVisible(ctx, alignment: 0.5, duration: const Duration(milliseconds: 250)));
      });
    }
  }

  void _onMapTap(LatLng point) {
    _focus.unfocus();
    if (_busy) return;
    // En mode « Choisir sur la carte », ou pour ajuster un lieu déjà choisi.
    if (_picking || _chosen != null) unawaited(_pinAt(point.latitude, point.longitude));
  }

  Future<void> _pinAt(double lat, double lng) async {
    try {
      final p = await _api.reverse(lat, lng);
      if (!mounted) return;
      await _choose(p);
      if (mounted && p.inZone) _showToast('Lieu placé. Touchez la carte pour l’ajuster.');
    } on LivrasPickerException catch (e) {
      if (mounted) _handle(e);
    }
  }

  Future<void> _locate() async {
    final locate = widget.locate;
    if (locate == null || _locating) return;
    setState(() => _locating = true);
    LivrasPosition? pos;
    try {
      pos = await locate();
    } catch (_) {
      pos = null;
    }
    if (!mounted) return;
    setState(() => _locating = false);
    if (pos == null) {
      _showToast('Position non disponible : autorisez la localisation ou cherchez l’adresse.', ok: false);
      return;
    }
    await _pinAt(pos.latitude, pos.longitude);
  }

  Future<void> _confirm() async {
    final p = _chosen;
    if (p == null || _busy) return;
    setState(() => _busy = true);
    try {
      final r = await _api.confirm(p);
      var code = r.code;
      var state = r.state;
      // Mode redirect (schéma de l'app) : le code est dans l'adresse de retour.
      if (code == null && r.redirectUrl != null) {
        final q = Uri.tryParse(r.redirectUrl!)?.queryParameters ?? const {};
        code = q['code'];
        state = q['state'];
      }
      if (code == null) throw LivrasPickerException(500, 'UNKNOWN', 'Une erreur est survenue. Réessayez.');
      if (!mounted) return;
      final result = LivrasAddressResult(code: code, state: state);
      setState(() {
        _busy = false;
        _stage = _Stage.done;
        _tiles = null;
      });
      _leaveTimer = Timer(const Duration(milliseconds: 1200), () {
        if (mounted) widget.onConfirmed(result);
      });
    } on LivrasPickerException catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _handle(e);
    }
  }

  void _handle(LivrasPickerException e) {
    if (e.code == 'SESSION_EXPIRED') {
      unawaited(_start());
      return;
    }
    _showToast(e.message, ok: false);
  }

  void _showToast(String text, {bool ok = true}) {
    _toastTimer?.cancel();
    setState(() => _toast = (text: text, ok: ok));
    _toastTimer = Timer(Duration(milliseconds: ok ? 2400 : 4000), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  void _afterFrame(VoidCallback fn) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_mapReady) return;
      try {
        fn();
      } catch (_) {
        // La carte n'a pas encore sa taille : le cadrage se fera au prochain choix.
      }
    });
  }

  LatLng? get _pickupPoint {
    final p = _info?.pickup;
    return p == null ? null : LatLng(p.latitude, p.longitude);
  }

  // ---------- Écrans ----------

  @override
  Widget build(BuildContext context) {
    final partner = _info?.partner;
    final brand = partner?.color ?? Palette.green;
    final onBrand = partner?.onColor ?? Palette.ink;
    final lightIcons = partner != null && onBrand.computeLuminance() > 0.5;
    final theme = ThemeData(
      useMaterial3: true,
      fontFamily: kFont,
      colorScheme: ColorScheme.fromSeed(seedColor: brand).copyWith(primary: brand, onPrimary: onBrand, surface: Colors.white),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: Palette.ink,
        selectionColor: brand.withValues(alpha: 0.35),
        selectionHandleColor: Palette.ink,
      ),
    );
    final top = MediaQuery.paddingOf(context).top;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: lightIcons ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Theme(
        data: theme,
        child: DefaultTextStyle(
          style: poppins(14),
          child: Scaffold(
            backgroundColor: Colors.white,
            resizeToAvoidBottomInset: true,
            body: Stack(
              children: [
                Column(
                  children: [
                    if (partner != null) _header(partner, compact: _typing) else _bareTop(),
                    Expanded(child: _content()),
                  ],
                ),
                if (_toast case final t?)
                  Positioned(
                    left: 12,
                    right: 12,
                    top: top + 12,
                    child: MessageCard(text: t.text, ok: t.ok, onTap: () => setState(() => _toast = null)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _content() => switch (_stage) {
    _Stage.loading => const Padding(padding: EdgeInsets.all(16), child: Align(alignment: Alignment.topLeft, child: Skeleton())),
    _Stage.ready => _ready(),
    _Stage.expired => _ending(
      icon: 'clock',
      bad: true,
      title: 'Ce lien a expiré',
      text: 'Revenez sur ${_partnerName()} pour recommencer le choix de l’adresse. Rien n’a été perdu.',
      action: widget.onClose == null ? null : ('Revenir sur ${_partnerName()}', widget.onClose!),
    ),
    _Stage.failed => _ending(
      icon: 'alert',
      bad: true,
      title: 'Le sélecteur ne répond pas',
      text: _problem ?? 'Une erreur est survenue. Réessayez.',
      action: ('Réessayer', () => unawaited(_start())),
    ),
    _Stage.done =>
      _chosen != null
          ? _ending(
            icon: 'check',
            title: 'Adresse confirmée',
            text:
                _estimate == null
                    ? '${_chosen!.label}, ${_chosen!.secondary}.'
                    : '${_chosen!.label}, ${_chosen!.secondary}. Livraison ${fcfa(_estimate!.deliveryFee)}, environ ${minutes(_estimate!.durationS)}.',
            leaving: true,
          )
          : _ending(
            icon: 'check',
            title: 'Adresse confirmée',
            text: 'Cette adresse est déjà confirmée.',
            action: widget.onClose == null ? null : ('Revenir sur ${_partnerName()}', widget.onClose!),
          ),
  };

  String _partnerName() => _info?.partner.name ?? 'l’app du marchand';

  /// Clavier ouvert pendant la recherche : on fait de la place aux propositions.
  bool get _typing => _stage == _Stage.ready && _chosen == null && MediaQuery.viewInsetsOf(context).bottom > 0;

  Widget _header(LivrasPartner p, {bool compact = false}) {
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      width: double.infinity,
      color: p.color,
      padding: EdgeInsets.fromLTRB(18, (compact ? 8 : 14) + top, widget.onClose == null ? 18 : 8, compact ? 8 : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(color: p.onColor, borderRadius: BorderRadius.circular(10)),
                alignment: Alignment.center,
                child:
                    p.logoUrl != null
                        ? Image.network(
                          p.logoUrl!,
                          width: 34,
                          height: 34,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => _initials(p),
                        )
                        : _initials(p),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  p.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: poppins(14, weight: FontWeight.w600, color: p.onColor, height: 1.3),
                ),
              ),
              if (widget.onClose != null) _closeButton(p.onColor),
            ],
          ),
          if (!compact) ...[
            const SizedBox(height: 12),
            Semantics(
              header: true,
              child: Text('Adresse de livraison', style: poppins(21, weight: FontWeight.w600, color: p.onColor, height: 1.2)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _initials(LivrasPartner p) => Text(p.initials, style: poppins(13, weight: FontWeight.w600, color: p.color, height: 1));

  /// Avant de connaître le partenaire : seulement de quoi fermer.
  Widget _bareTop() {
    final top = MediaQuery.paddingOf(context).top;
    return Container(
      height: top + 56,
      padding: EdgeInsets.only(top: top, right: 8),
      alignment: Alignment.centerRight,
      child: widget.onClose != null ? _closeButton(Palette.ink) : null,
    );
  }

  Widget _closeButton(Color color) => Tooltip(
    message: 'Fermer',
    child: InkResponse(
      onTap: () {
        _focus.unfocus();
        widget.onClose?.call();
      },
      radius: 22,
      child: Semantics(
        button: true,
        label: 'Fermer',
        child: SizedBox(width: 44, height: 44, child: Center(child: LineIcon('x', size: 22, color: color))),
      ),
    ),
  );

  Widget _ready() {
    final info = _info!;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final mapHeight = (MediaQuery.sizeOf(context).height * 0.36).clamp(200.0, 340.0);
    final chosen = _chosen;
    final showList = chosen == null && _search == _Search.results && _results.isNotEmpty;
    final showMap = chosen != null || _search == _Search.idle || _search == _Search.empty;
    final hint = switch (_search) {
      _Search.short => 'Encore quelques lettres…',
      _Search.searching => 'Recherche…',
      _Search.results => 'Proposés d’abord autour de la boutique.',
      _ => null,
    };

    final typing = _typing;
    final children = <Widget>[
      if (!typing) _pickupCard(info.pickup),
      if (chosen == null) ..._find(chips: !typing),
      if (chosen == null && hint != null) Text(hint, style: poppins(12.5, color: Palette.muted)),
      if (showList) _suggestions(),
      if (chosen == null && _search == _Search.empty) _noResult(),
      Offstage(offstage: !showMap, child: _mapView(info, mapHeight)),
      if (chosen != null) KeyedSubtree(key: _chosenKey, child: _chosenCard(chosen, _estimate)),
    ];

    final ok = chosen != null && _estimate != null && _estimate!.inZone && !_busy;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            controller: _scroll,
            physics: _mapPointers.isNotEmpty ? const NeverScrollableScrollPhysics() : const ClampingScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0 && !(children[i] is Offstage && !showMap)) const SizedBox(height: 12),
                  children[i],
                ],
              ],
            ),
          ),
        ),
        // Pendant la saisie, le bouton (inutilisable) laisse la place aux propositions.
        if (!keyboard) _foot(action: _cta('Confirmer cette adresse', ok ? _confirm : null, busy: _busy)),
      ],
    );
  }

  Widget _pickupCard(LivrasPickup p) => Semantics(
    container: true,
    excludeSemantics: true,
    label: 'Récupération : ${p.name}, ${p.address}. Adresse fixée par la boutique.',
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Palette.soft,
        border: Border.all(color: Palette.line),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: Palette.ink, borderRadius: BorderRadius.circular(10)),
            alignment: Alignment.center,
            child: const LineIcon('store', size: 17, color: Colors.white),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Récupération', style: poppins(11.5, weight: FontWeight.w500, color: Palette.muted, height: 1.35)),
                Text('${p.name} · ${p.address}', style: poppins(13, weight: FontWeight.w600, height: 1.35)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          const LineIcon('lock', size: 12, color: Palette.muted),
          const SizedBox(width: 4),
          Text('Fixée', style: poppins(11, weight: FontWeight.w600, color: Palette.muted)),
        ],
      ),
    ),
  );

  List<Widget> _find({bool chips = true}) {
    final focused = _focus.hasFocus;
    final brand = _info?.partner.color ?? Palette.green;
    return [
      Text('Où livrer ?', style: poppins(13, weight: FontWeight.w600)),
      GestureDetector(
        onTap: _focus.requestFocus,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          constraints: const BoxConstraints(minHeight: 50),
          padding: const EdgeInsets.only(left: 14, right: 6),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: focused ? Palette.ink : Palette.line, width: 1.5),
            boxShadow: focused ? [BoxShadow(color: brand.withValues(alpha: 0.35), spreadRadius: 3)] : null,
          ),
          child: Row(
            children: [
              const LineIcon('search', color: Palette.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  label: 'Où livrer ?',
                  child: TextField(
                    controller: _input,
                    focusNode: _focus,
                    style: poppins(16, height: 1.4),
                    textInputAction: TextInputAction.search,
                    autocorrect: false,
                    enableSuggestions: false,
                    cursorColor: Palette.ink,
                    decoration: InputDecoration.collapsed(
                      hintText: 'Quartier, rue ou repère',
                      hintStyle: poppins(16, color: Palette.placeholder, height: 1.4),
                    ),
                    onChanged: _onType,
                    onSubmitted: _onSubmit,
                    onTapOutside: (_) => _focus.unfocus(),
                  ),
                ),
              ),
              if (_input.text.isNotEmpty)
                Tooltip(
                  message: 'Effacer',
                  child: InkResponse(
                    onTap: _clear,
                    radius: 20,
                    child: const SizedBox(
                      width: 40,
                      height: 40,
                      child: Center(child: LineIcon('x', size: 16, color: Palette.muted)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      if (chips)
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.locate != null) ...[
                Expanded(child: _chip('gps', 'Ma position', _locating ? null : _locate)),
                const SizedBox(width: 8),
              ],
              Expanded(child: _chip('pin', 'Choisir sur la carte', _togglePick, pressed: _picking)),
            ],
          ),
        ),
    ];
  }

  Widget _chip(String icon, String label, VoidCallback? onTap, {bool pressed = false}) {
    return Semantics(
      toggled: icon == 'pin' ? pressed : null,
      child: Material(
        color: pressed ? Palette.soft : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: pressed ? Palette.ink : Palette.line),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap:
              onTap == null
                  ? null
                  : () {
                    _focus.unfocus();
                    onTap();
                  },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Opacity(
              opacity: onTap == null ? 0.5 : 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    LineIcon(icon, size: 16),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(label, textAlign: TextAlign.center, style: poppins(13, weight: FontWeight.w600, height: 1.3)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _suggestions() => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(14)),
    child: Column(
      children: [
        for (var i = 0; i < _results.length; i++) ...[
          if (i > 0) const Divider(height: 1, thickness: 1, color: Palette.line),
          _suggestion(_results[i]),
        ],
      ],
    ),
  );

  Widget _suggestion(LivrasPlace p) => Material(
    color: Colors.white,
    child: InkWell(
      onTap: () => unawaited(_choose(p)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: const BoxDecoration(color: Palette.soft, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: const LineIcon('pin', size: 16, color: Palette.muted),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.label, style: poppins(13.5, weight: FontWeight.w600, height: 1.35)),
                  if (p.secondary.isNotEmpty) Text(p.secondary, style: poppins(12, color: Palette.muted, height: 1.4)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(p.inZone ? 'à ${km(p.distanceM)}' : 'hors zone', style: poppins(12, color: Palette.muted)),
          ],
        ),
      ),
    ),
  );

  Widget _noResult() => _message(
    bad: false,
    icon: 'search',
    strong: 'Aucun lieu trouvé pour « $_lastQuery ».',
    rest: ' Essayez un repère proche (pharmacie, école, carrefour) ou placez l’épingle sur la carte.',
    action: ('Placer l’épingle sur la carte', _togglePick),
  );

  Widget _message({
    required bool bad,
    required String icon,
    required String strong,
    required String rest,
    (String, VoidCallback)? action,
  }) {
    final fg = bad ? Palette.red : const Color(0xFF334155);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: bad ? Palette.redSoft : Palette.soft, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: LineIcon(icon, color: fg)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [TextSpan(text: strong, style: const TextStyle(fontWeight: FontWeight.w600)), TextSpan(text: rest)],
                  ),
                  style: poppins(13, color: fg, height: 1.45),
                ),
                if (action != null) ...[const SizedBox(height: 4), _link(action.$1, action.$2, color: fg)],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _link(String label, VoidCallback onTap, {Color color = Palette.ink}) => InkWell(
    onTap: () {
      _focus.unfocus();
      onTap();
    },
    borderRadius: BorderRadius.circular(6),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 32),
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        child: Text(
          label,
          style: poppins(
            12.5,
            weight: FontWeight.w600,
            color: color,
            height: 1.3,
          ).copyWith(decoration: TextDecoration.underline, decorationColor: color),
        ),
      ),
    ),
  );

  Widget _mapView(LivrasSessionInfo info, double height) {
    final brand = info.partner.color;
    final pickup = LatLng(info.pickup.latitude, info.pickup.longitude);
    final c = _chosen;
    final e = _estimate;
    final tiles = _tiles ??= NetworkTileProvider(httpClient: widget.httpClient, silenceExceptions: true);
    final outOfZone = c != null && !(e?.inZone ?? c.inZone);
    return Semantics(
      key: _mapKey,
      container: true,
      label: 'Carte : la boutique et le lieu de livraison',
      child: Listener(
        onPointerDown: (ev) => setState(() => _mapPointers.add(ev.pointer)),
        onPointerUp: (ev) => setState(() => _mapPointers.remove(ev.pointer)),
        onPointerCancel: (ev) => setState(() => _mapPointers.remove(ev.pointer)),
        child: Container(
          height: height,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Palette.mapBackground,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Palette.line),
          ),
          foregroundDecoration:
              _picking
                  ? BoxDecoration(border: Border.all(color: brand, width: 3), borderRadius: BorderRadius.circular(16))
                  : null,
          child: Stack(
            children: [
              FlutterMap(
                mapController: _map,
                options: MapOptions(
                  initialCenter: pickup,
                  initialZoom: 14,
                  minZoom: 9,
                  maxZoom: 19,
                  backgroundColor: Palette.mapBackground,
                  interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                  onTap: (_, point) => _onMapTap(point),
                  onMapReady: () => _mapReady = true,
                ),
                children: [
                  TileLayer(
                    urlTemplate: info.tilesUrl,
                    // Images « @2x » du serveur sur un écran haute définition, seulement si
                    // l'adresse le prévoit ({r}) : sinon flutter_map chargerait 4 fois plus d'images.
                    retinaMode: info.tilesUrl.contains('{r}') && RetinaMode.isHighDensity(context),
                    userAgentPackageName: 'online.livras.adresse',
                    tileProvider: tiles,
                    maxZoom: 19,
                  ),
                  if (e != null && e.inZone && e.geometry.length > 1)
                    PolylineLayer(
                      polylines: [
                        Polyline(
                          points: [for (final g in e.geometry) LatLng(g.$1, g.$2)],
                          color: brand.withValues(alpha: 0.9),
                          strokeWidth: 5,
                        ),
                      ],
                    ),
                  MarkerLayer(
                    markers: [
                      Marker(point: pickup, width: 28, height: 28, child: const ShopMarker()),
                      if (c != null)
                        Marker(
                          point: LatLng(c.latitude, c.longitude),
                          width: 30,
                          height: 40,
                          alignment: Alignment.topCenter,
                          child: DropPin(color: outOfZone ? Palette.red : brand),
                        ),
                    ],
                  ),
                  // Mention obligatoire des cartes (OpenMapTiles, OpenStreetMap), toujours lisible.
                  Align(
                    alignment: Alignment.bottomRight,
                    child: Container(
                      margin: const EdgeInsets.only(left: 48),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: const BoxDecoration(
                        color: Color(0xD9FFFFFF),
                        borderRadius: BorderRadius.only(topLeft: Radius.circular(6)),
                      ),
                      child: Text(
                        info.tilesAttribution,
                        textAlign: TextAlign.right,
                        style: poppins(10.5, color: Palette.muted, height: 1.3),
                      ),
                    ),
                  ),
                ],
              ),
              if (_picking)
                Positioned(
                  left: 10,
                  right: 10,
                  top: 10,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(color: const Color(0xF2FFFFFF), borderRadius: BorderRadius.circular(10)),
                      child: Text(
                        'Touchez la carte à l’endroit de la livraison',
                        textAlign: TextAlign.center,
                        style: poppins(12, weight: FontWeight.w600, height: 1.3),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chosenCard(LivrasPlace p, LivrasEstimate? e) {
    final out = e != null ? !e.inZone : !p.inZone;
    if (out) {
      return _message(
        bad: true,
        icon: 'alert',
        strong: 'Livras ne livre pas encore ici.',
        rest: ' ${p.label}, ${p.secondary} est hors de la zone couverte. Choisissez un autre lieu.',
        action: ('Chercher une autre adresse', _clear),
      );
    }
    final brand = _info!.partner.color;
    final onBrand = _info!.partner.onColor;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: Palette.line), borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: brand, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: LineIcon('pin', size: 16, color: onBrand),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.label, style: poppins(14, weight: FontWeight.w600, height: 1.3)),
                    if (p.secondary.isNotEmpty) Text(p.secondary, style: poppins(12.5, color: Palette.muted, height: 1.4)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _link('Modifier', _clear),
            ],
          ),
          const SizedBox(height: 10),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _figure('Livraison', e == null ? null : fcfa(e.deliveryFee))),
                const SizedBox(width: 8),
                Expanded(child: _figure('Délai estimé', e == null ? null : minutes(e.durationS))),
                const SizedBox(width: 8),
                Expanded(child: _figure('Trajet', e == null ? null : km(e.distanceM))),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text('Prix calculé par Livras depuis la boutique.', style: poppins(12.5, color: Palette.muted, height: 1.4)),
        ],
      ),
    );
  }

  Widget _figure(String label, String? value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(color: Palette.soft, borderRadius: BorderRadius.circular(12)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: poppins(11, weight: FontWeight.w500, color: Palette.muted, height: 1.35)),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value ?? '…',
            maxLines: 1,
            softWrap: false,
            style: poppins(
              15,
              weight: FontWeight.w600,
              height: 1.35,
            ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ),
      ],
    ),
  );

  /// Écran de fin : expiré, panne ou confirmé. L'action éventuelle reste tout en bas.
  Widget _ending({
    required String icon,
    required String title,
    required String text,
    bool bad = false,
    bool leaving = false,
    (String, VoidCallback)? action,
  }) {
    final p = _info?.partner;
    final bg = bad ? Palette.redSoft : (p?.color ?? Palette.green);
    final fg = bad ? Palette.red : (p?.onColor ?? Palette.ink);
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Column(
      children: [
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
              child: Column(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
                    alignment: Alignment.center,
                    child: LineIcon(icon, size: 30, color: fg),
                  ),
                  const SizedBox(height: 12),
                  Semantics(
                    header: true,
                    child: Text(title, textAlign: TextAlign.center, style: poppins(20, weight: FontWeight.w600, height: 1.3)),
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: Text(text, textAlign: TextAlign.center, style: poppins(14, color: Palette.muted)),
                  ),
                  if (leaving) ...[
                    const SizedBox(height: 16),
                    Container(
                      width: 180,
                      height: 6,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(color: Palette.soft, borderRadius: BorderRadius.circular(99)),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: reduce ? 1 : 0.3, end: 1),
                        duration: const Duration(milliseconds: 1200),
                        curve: Curves.easeInOut,
                        builder:
                            (_, v, _) => FractionallySizedBox(
                              widthFactor: v,
                              alignment: Alignment.centerLeft,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: p?.color ?? Palette.green,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                              ),
                            ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text('Retour vers ${_partnerName()}…', style: poppins(12.5, color: Palette.muted)),
                  ],
                ],
              ),
            ),
          ),
        ),
        _foot(action: action == null ? null : _cta(action.$1, action.$2)),
      ],
    );
  }

  Widget _foot({Widget? action}) {
    final bottom = math.max(16.0, MediaQuery.paddingOf(context).bottom);
    return Container(
      decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: Palette.line))),
      padding: EdgeInsets.fromLTRB(16, 12, 16, bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(width: 8, height: 8, decoration: const BoxDecoration(color: Palette.green, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Flexible(child: Text('Livraison par Livras', style: poppins(11.5, weight: FontWeight.w500, color: Palette.muted))),
            ],
          ),
          if (action != null) ...[const SizedBox(height: 10), action],
        ],
      ),
    );
  }

  Widget _cta(String label, VoidCallback? onTap, {bool busy = false}) {
    final p = _info?.partner;
    final bg = p?.color ?? Palette.ink;
    final fg = p?.onColor ?? Colors.white;
    return Opacity(
      opacity: onTap == null && !busy ? 0.4 : 1,
      child: Material(
        key: const ValueKey('livras-cta'),
        color: bg,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap:
              onTap == null
                  ? null
                  : () {
                    _focus.unfocus();
                    onTap();
                  },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 50),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child:
                    busy
                        ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: fg)),
                            const SizedBox(width: 10),
                            Text('Confirmation…', style: poppins(15, weight: FontWeight.w600, color: fg, height: 1.3)),
                          ],
                        )
                        : Text(
                          label,
                          textAlign: TextAlign.center,
                          style: poppins(15, weight: FontWeight.w600, color: fg, height: 1.3),
                        ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
