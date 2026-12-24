import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../functions.dart';
import '../../services/api_client.dart';
import '../../theme/moovi_countries.dart';
import '../../theme/moovi_tokens.dart';
import '../ride/ride_style.dart';
import '../ride/schedule_picker.dart';
import '../ride/vehicle_markers.dart' show RideTypeIcon;

/// ─────────────────────────────────────────────
/// MODÈLE
/// ─────────────────────────────────────────────

/// Catégorie de course proposée : voiture, confort ou moto ([id] = valeur
/// `rideType` de l'API).
class RideOption {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;

  /// Catégorie affichée seulement si l'API en donne le prix (une ancienne
  /// API ne renvoie pas d'option `confort`).
  final bool optional;

  const RideOption({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.optional = false,
  });

  RideType get type => RideType.fromApi(id);
}

const List<RideOption> kRideOptions = [
  RideOption(
    id: 'voiture',
    title: 'Voiture',
    subtitle: '4 places',
    icon: Icons.local_taxi_rounded,
  ),
  RideOption(
    id: 'confort',
    title: 'Confort',
    subtitle: 'Véhicule haut de gamme',
    icon: Icons.local_taxi_rounded,
    optional: true,
  ),
  RideOption(
    id: 'moto',
    title: 'Moto',
    subtitle: 'Itinéraire le plus rapide',
    icon: Icons.two_wheeler_rounded,
  ),
];

/// Catégories affichées pour les prix [prices] de l'API : Voiture et Moto
/// toujours ; Confort seulement si l'API en donne le prix, ou tant que les
/// prix ne sont pas connus (calcul en cours ou échoué).
List<RideOption> visibleRideOptions(Map<String, RidePriceEstimate> prices) => [
      for (final option in kRideOptions)
        if (!option.optional || prices.isEmpty || prices.containsKey(option.id))
          option,
    ];

/// Bornes du sélecteur de prix d'une catégorie (`priceEstimates` de
/// `/api/maps/routes/compute`) : estimation proposée telle quelle, minimum
/// et plafond de l'API (voir [RidePriceEstimate]), pas de l'API.
/// Montants entiers.
class RidePriceRange {
  const RidePriceRange({
    required this.suggested,
    required this.min,
    required this.max,
    required this.step,
  });

  final int suggested;
  final int min;
  final int max;
  final int step;

  /// null tant que l'API n'a pas donné de prix pour la catégorie.
  /// [minOverride] : minimum renvoyé par l'API (`PRICE_TOO_LOW`).
  static RidePriceRange? of(RidePriceEstimate? estimate, {int? minOverride}) {
    if (estimate == null) return null;
    final min = math.max(estimate.min, minOverride ?? 0);
    final max = math.max(min, math.max(estimate.max, estimate.estimate));
    return RidePriceRange(
      suggested: estimate.estimate.clamp(min, max),
      min: min,
      max: max,
      step: math.max(1, estimate.step),
    );
  }

  int clamp(int price) => price.clamp(min, max);
  int decrement(int price) => clamp(price - step);
  int increment(int price) => clamp(price + step);
}

/// ─────────────────────────────────────────────
/// PANNEAU « VOTRE OFFRE » (maquette 79)
/// ─────────────────────────────────────────────

/// Panneau blanc pleine largeur : catégories (Voiture / Confort / Moto) avec
/// délai d'approche et prix, sélecteur de prix noir « − 2 500 FCFA + », bouton
/// « TROUVER UN CHAUFFEUR ». Le prix conseillé par l'API est proposé tel
/// quel ; le client peut l'ajuster par pas dans les bornes de l'API.
class RideSelectionSheet extends StatefulWidget {
  final double departureLat;
  final double departureLng;
  final double destinationLat;
  final double destinationLng;
  final String departureAddress;
  final String destinationAddress;
  final String distanceText;
  final String durationText;
  final int? distanceMeters;
  final int? durationSeconds;
  final String? polyline;

  /// Prix de l'API selon la distance (clé = catégorie).
  final Map<String, RidePriceEstimate> priceEstimates;

  /// Itinéraire (et donc prix) en cours de calcul.
  final bool routeLoading;

  /// Relance le calcul de l'itinéraire quand il a échoué.
  final VoidCallback? onRetryRoute;

  /// Délai d'approche du chauffeur le plus proche, par catégorie.
  final Map<String, int?> etaMinutes;

  /// Monnaie du client, si l'API ne la donne pas avec les prix.
  final String? currency;

  final DateTime? scheduledAt;

  /// Changer l'heure planifiée (libellé « Course prévue … »).
  final VoidCallback? onScheduleTap;

  /// L'heure planifiée n'est plus valable : l'écran repasse en « Maintenant ».
  final VoidCallback? onScheduleExpired;

  /// Message à afficher à l'utilisateur (erreur de création…).
  final ValueChanged<String> onMessage;
  final void Function(RideOption option, int price, String? rideId) onConfirm;

  const RideSelectionSheet({
    super.key,
    required this.onConfirm,
    required this.onMessage,
    required this.departureLat,
    required this.departureLng,
    required this.destinationLat,
    required this.destinationLng,
    this.departureAddress = 'Point de départ',
    this.destinationAddress = 'Destination',
    this.distanceText = '',
    this.durationText = '',
    this.distanceMeters,
    this.durationSeconds,
    this.polyline,
    this.priceEstimates = const {},
    this.routeLoading = false,
    this.onRetryRoute,
    this.etaMinutes = const {},
    this.currency,
    this.scheduledAt,
    this.onScheduleTap,
    this.onScheduleExpired,
  });

  @override
  State<RideSelectionSheet> createState() => _RideSelectionSheetState();
}

class _RideSelectionSheetState extends State<RideSelectionSheet> {
  RideOption _selected = kRideOptions.first;

  /// Prix proposé (null tant que l'API n'a pas donné de prix).
  int? _price;

  /// Le client a modifié le prix conseillé.
  bool _touched = false;
  bool _submitting = false;

  /// Minimum imposé par l'API après un refus `PRICE_TOO_LOW` (par catégorie).
  final Map<String, int> _minOverride = {};

  /// Code promo vérifié par l'API (null : aucun) ; Moovi Free Ride si
  /// [PromoCodeInfo.sponsored].
  PromoCodeInfo? _promo;
  bool _promoOpen = false;
  bool _promoBusy = false;
  String? _promoError;
  final TextEditingController _promoController = TextEditingController();

  RidePriceRange? _rangeFor(RideOption option) => RidePriceRange.of(
        widget.priceEstimates[option.id],
        minOverride: _minOverride[option.id],
      );

  RidePriceRange? get _range => _rangeFor(_selected);

  /// Prix maximum d'une course sponsorisée (null : pas de plafond), arrondi
  /// au pas inférieur de la catégorie : l'API arrondit le prix demandé au pas
  /// le plus proche avant de le comparer au plafond (2 030 serait envoyé
  /// 2 050, refusé ; 2 000 passe).
  int? get _promoCap {
    final cap = _promo?.sponsored == true ? _promo!.maxAmount : null;
    if (cap == null) return null;
    final step = _range?.step ?? 1;
    return cap - cap % step;
  }

  /// Prix maximum du sélecteur : plafond de l'API, ou du code sponsorisé.
  int? get _maxPrice {
    final range = _range;
    if (range == null) return null;
    final cap = _promoCap;
    return cap == null
        ? range.max
        : math.max(range.min, math.min(range.max, cap));
  }

  /// Trajet trop cher pour le code sponsorisé (minimum au-dessus du plafond).
  bool get _overCap {
    final cap = _promoCap;
    final range = _range;
    return cap != null && range != null && range.min > cap;
  }

  /// Le prix a été baissé par le plafond du code sponsorisé (rétabli au
  /// prix conseillé si le code est retiré).
  bool _clampedByCap = false;

  /// Prix ramené sous le plafond du code sponsorisé.
  void _clampToCap() {
    final max = _maxPrice;
    final price = _price;
    final range = _range;
    if (max == null || price == null || range == null || price <= max) return;
    _price = max;
    _touched = _price != range.suggested;
    _clampedByCap = true;
  }

  Future<void> _applyPromo() async {
    final code = _promoController.text.trim();
    if (code.isEmpty || _promoBusy) return;
    setState(() {
      _promoBusy = true;
      _promoError = null;
    });
    try {
      final info =
          await checkPromoCode(code, currency: _currencyFor(_selected));
      if (!mounted) return;
      setState(() {
        _promo = info;
        // Code tel que l'API l'a reconnu (majuscules) : plus « en attente ».
        _promoController.text = info.code;
        _promoBusy = false;
        _clampToCap();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _promoBusy = false;
        _promoError = errorMessage(e);
      });
    }
  }

  /// Oublie le code vérifié. Un prix baissé seulement à cause de son plafond
  /// revient au prix conseillé.
  void _dropPromo() {
    _promo = null;
    if (_clampedByCap) {
      _price = _range?.suggested ?? _price;
      _touched = false;
    }
    _clampedByCap = false;
  }

  void _removePromo() => setState(() {
        _dropPromo();
        _promoError = null;
        _promoController.clear();
      });

  /// Code saisi mais pas (ou plus) appliqué : texte du champ ouvert sans
  /// code vérifié correspondant.
  bool get _promoPending {
    final typed = _promoController.text.trim().toUpperCase();
    return _promoOpen && typed.isNotEmpty && typed != _promo?.code;
  }

  @override
  void dispose() {
    _promoController.dispose();
    super.dispose();
  }

  /// Catégories affichées (Confort seulement si l'API la propose).
  List<RideOption> get _options => visibleRideOptions(widget.priceEstimates);

  /// Monnaie des prix de la catégorie (champ `currency` de l'API).
  String? _currencyFor(RideOption option) =>
      widget.priceEstimates[option.id]?.currency ?? widget.currency;

  /// « (70 % de l'estimation) » calculé à partir du minimum et de
  /// l'estimation renvoyés par l'API ; vide si le calcul n'a pas de sens.
  String _minPercentSuffix(num? min, {num? estimate}) {
    final percent = boundPercentLabel(
        min, estimate ?? widget.priceEstimates[_selected.id]?.estimate);
    return percent == null ? '' : ' ($percent de l\'estimation)';
  }

  @override
  void initState() {
    super.initState();
    _price = _range?.suggested;
  }

  @override
  void didUpdateWidget(covariant RideSelectionSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Les prix arrivent avec l'itinéraire (ou changent avec lui) : prix
    // conseillé repris tant que le client n'y a pas touché.
    if (oldWidget.priceEstimates != widget.priceEstimates) {
      _minOverride.clear();
      // Catégorie choisie absente des nouveaux prix (Confort sans prix de
      // l'API) : retour à la première catégorie.
      if (!_options.any((o) => o.id == _selected.id)) {
        _selected = kRideOptions.first;
        _touched = false;
      }
      final range = _range;
      if (range == null) {
        _price = null;
        _touched = false;
      } else if (!_touched || _clampedByCap || _price == null) {
        // Prix baissé seulement par le plafond du code : repris du nouveau
        // prix conseillé (puis rabaissé au plafond ci-dessous), pour que
        // « Retirer » rétablisse le bon prix.
        _price = range.suggested;
        _touched = false;
      } else {
        _price = range.clamp(_price!);
      }
      _clampedByCap = false;
      _clampToCap();
    }
  }

  void _select(RideOption option) {
    setState(() {
      _selected = option;
      _price = _rangeFor(option)?.suggested;
      _touched = false;
      _clampedByCap = false;
      _clampToCap();
    });
  }

  void _step(int Function(int) change) {
    final price = _price;
    if (price == null) return;
    setState(() {
      _price = change(price);
      _touched = _price != _range?.suggested;
      _clampedByCap = false;
    });
  }

  Future<void> _submit() async {
    // Vérification du code en cours : la commande attend son résultat.
    if (_submitting || _promoBusy || _price == null) return;
    if (_promoPending) {
      if (_promoError != null) {
        // Code refusé encore dans le champ : le passager le retire (×) pour
        // commander sans code, en connaissance de cause.
        widget.onMessage('Code promo refusé : retirez-le pour commander '
            'sans code.');
        return;
      }
      // Code saisi sans « Appliquer » : vérifié d'abord, sinon la course
      // partirait sans lui, au prix plein.
      final before = _price;
      await _applyPromo();
      if (!mounted || _promo == null) return;
      if (_price != before) {
        // Prix ramené au plafond du code sponsorisé : le passager voit le
        // nouveau prix avant de commander.
        widget.onMessage('Code appliqué : prix ramené au plafond du code. '
            'Vérifiez le prix puis commandez.');
        return;
      }
    }
    final price = _price;
    if (price == null) return;
    final cap = _promoCap;
    if (cap != null && price > cap) {
      widget.onMessage('Ce code offre une course jusqu\'à '
          '${formatMoney(cap, currency: _currencyFor(_selected))} : '
          'retirez le code pour commander ce trajet.');
      return;
    }
    final at = widget.scheduledAt;
    if (at != null && at.isBefore(DateTime.now().add(kScheduleMinDelay))) {
      widget.onScheduleExpired?.call();
      widget.onMessage('L\'heure planifiée est trop proche (15 min minimum) : '
          'choisissez une autre heure ou commandez maintenant.');
      return;
    }
    setState(() => _submitting = true);
    try {
      final rideId = await addRide(
        departureLat: widget.departureLat,
        departureLng: widget.departureLng,
        destinationLat: widget.destinationLat,
        destinationLng: widget.destinationLng,
        price: price,
        departureAddress: widget.departureAddress,
        destinationAddress: widget.destinationAddress,
        rideType: _selected.id,
        distanceText: widget.distanceText,
        durationText: widget.durationText,
        distanceMeters: widget.distanceMeters,
        durationSeconds: widget.durationSeconds,
        polyline: widget.polyline,
        promoCode: _promo?.code,
        scheduledAt: at,
      );
      if (!mounted) return;
      setState(() => _submitting = false);
      if (rideId == null) {
        widget.onMessage('Impossible de créer la course. Réessayez.');
        return;
      }
      widget.onConfirm(_selected, price, rideId);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      final active = e.details?['activeRideId']?.toString();
      if (e.code == 'ACTIVE_RIDE_EXISTS' && active != null) {
        // Une course est déjà en cours : on la reprend.
        widget.onMessage(e.message);
        widget.onConfirm(_selected, price, active);
        return;
      }
      if (e.code == 'INVALID_PROMO_CODE' ||
          (e.code?.startsWith('PROMO_') ?? false)) {
        // Code devenu invalide (épuisé, déjà utilisé…) : on le signale sur
        // le champ, le prix baissé par son plafond revient au prix
        // conseillé ; le passager retire le code pour commander sans lui.
        setState(() {
          _promoError = e.message;
          if (e.code != 'PROMO_OVER_CAP') _dropPromo();
          _promoOpen = true;
        });
        widget.onMessage(e.message);
        return;
      }
      if (e.code == 'INVALID_SCHEDULE') {
        widget.onScheduleExpired?.call();
        widget.onMessage('Heure de prise en charge invalide : entre 15 min '
            'et 7 jours à l\'avance.');
        return;
      }
      if (e.code == 'PRICE_TOO_LOW') {
        // Prix sous le minimum de l'API : on remonte à ce minimum.
        final min = asNum(e.details?['min'])?.round();
        if (min != null) {
          setState(() {
            _minOverride[_selected.id] = min;
            final range = _range;
            if (range != null) {
              _price = range.clamp(price);
              _touched = _price != range.suggested;
            }
          });
          widget.onMessage('Prix trop bas : minimum '
              '${formatMoney(min, currency: _currencyFor(_selected))}'
              '${_minPercentSuffix(min, estimate: asNum(e.details?['estimate']))}.');
          return;
        }
      }
      // Ex. SCHEDULED_RIDE_EXISTS, PRICE_OUT_OF_RANGE.
      widget.onMessage(errorMessage(e));
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      widget.onMessage(errorMessage(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    final range = _range;
    final at = widget.scheduledAt;
    final currency = _currencyFor(_selected);
    final minHint = range != null && _price != null && _price! <= range.min
        ? 'Prix minimum : ${formatMoney(range.min, currency: currency)}'
            '${_minPercentSuffix(range.min)}'
        : null;

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        boxShadow: [
          BoxShadow(
              color: Color(0x1F000000), blurRadius: 20, offset: Offset(0, -4)),
        ],
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 24, 20, 14 + bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final option in _options) ...[
              _CategoryPill(
                option: option,
                selected: option.id == _selected.id,
                eta: widget.etaMinutes[option.id],
                price: _rangeFor(option)?.suggested,
                currency: _currencyFor(option),
                onTap: () => _select(option),
              ),
              const SizedBox(height: 12),
            ],
            const SizedBox(height: 4),
            if (range != null && _price != null)
              _PriceStepper(
                price: _price!,
                currency: currency,
                canDecrease: _price! > range.min,
                canIncrease: _price! < (_maxPrice ?? range.max),
                onDecrease: () => _step(range.decrement),
                onIncrease: () => _step((p) =>
                    math.min(range.increment(p), _maxPrice ?? range.max)),
              )
            else
              _PricePending(
                loading: widget.routeLoading,
                onRetry: widget.onRetryRoute,
              ),
            if (minHint != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  minHint,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: MooviColors2.action,
                  ),
                ),
              )
            else if (range != null &&
                _touched &&
                range.suggested <= (_maxPrice ?? range.max))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Center(
                  child: GestureDetector(
                    onTap: () => setState(() {
                      _price = range.suggested;
                      _touched = false;
                    }),
                    child: Text.rich(
                      TextSpan(children: [
                        TextSpan(
                          text: 'Prix conseillé : '
                              '${formatMoney(range.suggested, currency: currency)}  ',
                        ),
                        const TextSpan(
                          text: 'Rétablir',
                          style: TextStyle(
                            color: MooviColors2.action,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ]),
                      style: MooviText.muted.copyWith(fontSize: 12.5),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 10),
            _PromoSection(
              promo: _promo,
              open: _promoOpen,
              busy: _promoBusy,
              error: _promoError,
              overCap: _overCap,
              currency: currency,
              controller: _promoController,
              onOpen: () => setState(() => _promoOpen = true),
              onApply: _applyPromo,
              onRemove: _removePromo,
              // Nouveau code tapé après un refus : il sera vérifié à la
              // commande.
              onChanged: (_) {
                if (_promoError != null && _promo == null) {
                  setState(() => _promoError = null);
                }
              },
            ),
            if (at != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: InkWell(
                  onTap: widget.onScheduleTap,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.event_rounded,
                            size: 18, color: MooviColors2.action),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Course prévue ${formatScheduleLong(at)}',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: MooviColors2.brown,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 16),
            _FindDriverButton(
              label:
                  at == null ? 'TROUVER UN CHAUFFEUR' : 'PLANIFIER LA COURSE',
              loading: _submitting,
              onTap: _price == null || _promoBusy ? null : _submit,
            ),
          ],
        ),
      ),
    );
  }
}

/// Pilule d'une catégorie : orange (#ED6731) si choisie, noire sinon.
class _CategoryPill extends StatelessWidget {
  const _CategoryPill({
    required this.option,
    required this.selected,
    required this.eta,
    required this.price,
    required this.currency,
    required this.onTap,
  });

  final RideOption option;
  final bool selected;
  final int? eta;
  final int? price;
  final String? currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final subtitle =
        eta == null ? option.subtitle : '${option.subtitle} • $eta min';
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 74,
          padding: const EdgeInsets.fromLTRB(12, 0, 22, 0),
          decoration: BoxDecoration(
            color: selected ? MooviColors2.selected : MooviColors2.ink,
            borderRadius: BorderRadius.circular(37),
            border: selected
                ? Border.all(color: Colors.white, width: 2)
                : Border.all(color: MooviColors2.ink, width: 2),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: MooviColors2.selected.withValues(alpha: 0.4),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: RideTypeIcon(
                  option.type,
                  carIcon: option.icon,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      option.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                price == null ? '—' : formatMoney(price, currency: currency),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sélecteur de prix noir : « − 2 500 FCFA [billet] + ».
class _PriceStepper extends StatelessWidget {
  const _PriceStepper({
    required this.price,
    required this.currency,
    required this.canDecrease,
    required this.canIncrease,
    required this.onDecrease,
    required this.onIncrease,
  });

  final int price;
  final String? currency;
  final bool canDecrease;
  final bool canIncrease;
  final VoidCallback onDecrease;
  final VoidCallback onIncrease;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: MooviColors2.ink,
        borderRadius: BorderRadius.circular(32),
      ),
      child: Row(
        children: [
          _StepButton(
            icon: Icons.remove_rounded,
            tooltip: 'Baisser le prix',
            onTap: canDecrease ? onDecrease : null,
          ),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    formatAmount(price),
                    style: const TextStyle(
                      color: Color(0xFFDADADA),
                      fontSize: 26,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    currencyLabel(currency),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.payments_rounded,
                      color: MooviColors2.success, size: 20),
                ],
              ),
            ),
          ),
          _StepButton(
            icon: Icons.add_rounded,
            tooltip: 'Augmenter le prix',
            onTap: canIncrease ? onIncrease : null,
          ),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.icon, required this.tooltip, this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0xFF2E2E2E),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 46,
            height: 46,
            child: Icon(
              icon,
              size: 20,
              color: onTap == null
                  ? Colors.white.withValues(alpha: 0.3)
                  : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// Code promo : lien « J'ai un code promo », champ de saisie, puis avantage
/// appliqué (course sponsorisée par Moovi ou réduction) avec « Retirer ».
class _PromoSection extends StatelessWidget {
  const _PromoSection({
    required this.promo,
    required this.open,
    required this.busy,
    required this.error,
    required this.overCap,
    required this.currency,
    required this.controller,
    required this.onOpen,
    required this.onApply,
    required this.onRemove,
    this.onChanged,
  });

  final PromoCodeInfo? promo;
  final bool open;
  final bool busy;
  final String? error;

  /// Trajet trop cher pour le code sponsorisé.
  final bool overCap;
  final String? currency;
  final TextEditingController controller;
  final VoidCallback onOpen;
  final VoidCallback onApply;

  /// Retire le code (appliqué, ou saisi / refusé dans le champ).
  final VoidCallback onRemove;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final applied = promo;
    if (applied != null) {
      final cap = applied.maxAmount;
      final title = applied.sponsored
          ? 'Course sponsorisée par Moovi'
          : 'Code ${applied.code} appliqué';
      final subtitle = applied.sponsored
          ? overCap
              ? 'Ce trajet dépasse le plafond du code '
                  '(${formatMoney(cap ?? 0, currency: currency)}).'
              : 'Vous ne payez rien'
                  '${cap != null ? ' (course jusqu\'à ${formatMoney(cap, currency: currency)})' : ''}.'
          : '- ${formatMoney(applied.discountAmount ?? 0, currency: currency)} '
              'sur votre course.';
      // Refus de l'API à la commande (ex. PROMO_OVER_CAP) : affiché ici.
      final warning = error != null || overCap;
      return Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        decoration: BoxDecoration(
          color: warning
              ? MooviColors2.peach
              : MooviColors2.success.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: warning
                ? MooviColors2.peachStrong
                : MooviColors2.success.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          children: [
            Icon(
              applied.sponsored
                  ? Icons.card_giftcard_rounded
                  : Icons.local_offer_rounded,
              color: warning ? MooviColors2.action : MooviColors2.success,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: MooviColors2.brown,
                    ),
                  ),
                  Text(
                    error ?? subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight:
                          error != null ? FontWeight.w600 : FontWeight.w400,
                      color: error != null
                          ? MooviColors2.action
                          : MooviColors2.brown,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onRemove,
              child: const Text(
                'Retirer',
                style: TextStyle(
                  color: MooviColors2.action,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
    }
    if (!open) {
      return Center(
        child: TextButton.icon(
          onPressed: onOpen,
          icon: const Icon(Icons.local_offer_outlined,
              size: 18, color: MooviColors2.action),
          label: const Text(
            'J\'ai un code promo',
            style: TextStyle(
              color: MooviColors2.action,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('promo-code-field'),
                controller: controller,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => onApply(),
                onChanged: onChanged,
                decoration: InputDecoration(
                  hintText: 'Code promo',
                  isDense: true,
                  // Vide le champ : commande sans code (après un refus).
                  suffixIcon: IconButton(
                    key: const ValueKey('promo-code-clear'),
                    tooltip: 'Retirer le code',
                    onPressed: busy ? null : onRemove,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 44,
              child: ElevatedButton(
                onPressed: busy ? null : onApply,
                style: ElevatedButton.styleFrom(
                  backgroundColor: MooviColors2.navy,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  elevation: 0,
                ),
                child: busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text('Appliquer'),
              ),
            ),
          ],
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              error!,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: MooviColors2.action,
              ),
            ),
          ),
      ],
    );
  }
}

/// Prix pas encore connu : calcul en cours, ou échec avec « Réessayer ».
class _PricePending extends StatelessWidget {
  const _PricePending({required this.loading, this.onRetry});

  final bool loading;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: MooviColors2.ink,
        borderRadius: BorderRadius.circular(32),
      ),
      child: loading
          ? const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                ),
                SizedBox(width: 12),
                Text('Calcul du prix…',
                    style: TextStyle(color: Colors.white, fontSize: 14)),
              ],
            )
          : Row(
              children: [
                const Expanded(
                  child: Text(
                    'Prix indisponible pour ce trajet.',
                    style: TextStyle(color: Colors.white, fontSize: 13.5),
                  ),
                ),
                if (onRetry != null)
                  TextButton(
                    onPressed: onRetry,
                    style: TextButton.styleFrom(
                        foregroundColor: MooviColors2.soft),
                    child: const Text('Réessayer',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
    );
  }
}

/// Bouton « TROUVER UN CHAUFFEUR → ».
class _FindDriverButton extends StatelessWidget {
  const _FindDriverButton({
    required this.label,
    required this.onTap,
    this.loading = false,
  });

  final String label;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 60,
      child: ElevatedButton(
        onPressed: loading ? null : onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: MooviColors2.action,
          foregroundColor: Colors.white,
          disabledBackgroundColor: MooviColors2.action.withValues(alpha: 0.45),
          disabledForegroundColor: Colors.white,
          shape: const StadiumBorder(),
          elevation: 4,
          shadowColor: MooviColors2.action.withValues(alpha: 0.4),
          padding: const EdgeInsets.symmetric(horizontal: 24),
        ),
        child: loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    color: Colors.white, strokeWidth: 2.4),
              )
            : Stack(
                alignment: Alignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MooviText.button.copyWith(letterSpacing: 0.4),
                    ),
                  ),
                  const Align(
                    alignment: Alignment.centerRight,
                    child: Icon(Icons.arrow_forward_rounded, size: 22),
                  ),
                ],
              ),
      ),
    );
  }
}
