// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../functions.dart';
import '../../services/api_client.dart';
import '../../theme/moovi_tokens.dart';
import '../ride/ride_cards.dart';
import '../ride/ride_style.dart';

// -----------------------------------------------------------------------------
// Modèles
// -----------------------------------------------------------------------------

/// Niveau du chauffeur (badge sur la photo).
enum DriverLevel {
  diamant(
      'Diamant', Color(0xFFFFD60A), Icons.diamond_outlined, MooviColors2.brown),
  or('Or', Color(0xFF6B6A1B), Icons.workspace_premium_rounded, Colors.white),
  platine(
      'Platine', Color(0xFF9AA5B1), Icons.military_tech_rounded, Colors.white);

  const DriverLevel(this.label, this.color, this.icon, this.iconColor);
  final String label;
  final Color color;
  final IconData icon;
  final Color iconColor;

  static DriverLevel fromString(String? value) {
    switch (value?.toLowerCase()) {
      case 'diamant':
        return DriverLevel.diamant;
      case 'platine':
        return DriverLevel.platine;
      default:
        return DriverLevel.or;
    }
  }
}

class DriverOffer {
  const DriverOffer({
    required this.id,
    required this.name,
    required this.rating,
    required this.level,
    required this.price,
    required this.arrivalMinutes,
    required this.car,
    required this.plate,
    this.photoUrl,
    this.driverId,
    this.expiresAt,
    this.lifetime = kOfferLifetime,
    this.revision = '',
  });

  /// Identifiant de l'offre (`POST /api/rides/<id>/offers/<offerId>/accept`).
  final String id;

  /// Identifiant du profil chauffeur.
  final String? driverId;
  final String name;
  final double rating;
  final DriverLevel level;

  /// Montant entier, dans la monnaie de la course (`currency`).
  final int price;
  final int arrivalMinutes;
  final String car;
  final String plate;
  final String? photoUrl;

  /// Fin de validité de l'offre, en heure de l'appareil (`expiresAt` de
  /// l'API corrigé du décalage d'horloge). null : pas de compte à rebours.
  final DateTime? expiresAt;

  /// Durée totale de validité (15 s), pour la jauge.
  final Duration lifetime;

  /// Version de l'offre : une nouvelle proposition du même chauffeur est
  /// une nouvelle carte avec un nouveau compte à rebours.
  final String revision;

  /// Clé unique de cette version de l'offre.
  String get key => '$id@$revision';

  /// Offre renvoyée par l'API (`GET /api/rides/<id>` → `offers`).
  /// [clockOffset] = heure serveur − heure de l'appareil (`serverTime`) ;
  /// [firstSeen] : repli si l'API ne donne pas `expiresAt`.
  factory DriverOffer.fromMap(
    String id,
    Map<String, dynamic> data, {
    Duration clockOffset = Duration.zero,
    DateTime? firstSeen,
  }) {
    final photo = data['photoUrl']?.toString();
    final serverExpiry = asDate(data['expiresAt']);
    final created = asDate(data['createdAt'] ?? data['timestamp']);
    var lifetime = kOfferLifetime;
    DateTime? expiresAt;
    if (serverExpiry != null) {
      expiresAt = serverExpiry.subtract(clockOffset);
      final span = created == null ? null : serverExpiry.difference(created);
      if (span != null && span > Duration.zero && span <= kOfferLifetime * 4) {
        lifetime = span;
      }
    } else if (firstSeen != null) {
      expiresAt = firstSeen.add(kOfferLifetime);
    }
    return DriverOffer(
      id: id,
      driverId: data['driverId']?.toString(),
      name: data['driverName']?.toString() ?? 'Chauffeur',
      rating: asNum(data['rating'])?.toDouble() ?? 0,
      level: DriverLevel.fromString(data['level']?.toString()),
      price: asNum(data['price'])?.round() ?? 0,
      arrivalMinutes: asNum(data['arrivalMinutes'])?.toInt() ?? 5,
      car: data['car']?.toString() ?? 'Véhicule',
      plate: data['plate']?.toString() ?? '',
      photoUrl: photo == null || photo.isEmpty ? null : photo,
      expiresAt: expiresAt,
      lifetime: lifetime,
      revision:
          (data['expiresAt'] ?? data['timestamp'] ?? data['createdAt'] ?? '')
              .toString(),
    );
  }

  /// L'offre a expiré (heure de l'appareil corrigée).
  bool get isExpired {
    final at = expiresAt;
    return at != null && !at.isAfter(DateTime.now());
  }

  /// Chauffeur attribué d'après la course (`GET /api/rides/<id>`), quand
  /// l'offre acceptée n'est pas connue (reprise de l'application).
  factory DriverOffer.fromRide(Map<String, dynamic> ride) {
    final photo = ride['driverPhotoUrl']?.toString();
    return DriverOffer(
      id: ride['driverId']?.toString() ?? '',
      driverId: ride['driverId']?.toString(),
      name: ride['driverName']?.toString() ?? 'Votre chauffeur',
      rating: asNum(ride['driverRating'])?.toDouble() ?? 0,
      level: DriverLevel.fromString(ride['driverLevel']?.toString()),
      price: (asNum(ride['finalPrice']) ?? asNum(ride['price']) ?? 0).round(),
      arrivalMinutes: 5,
      car: ride['driverCar']?.toString() ?? 'Véhicule',
      plate: ride['driverPlate']?.toString() ?? '',
      photoUrl: photo == null || photo.isEmpty ? null : photo,
    );
  }
}

enum OfferSort { price, rating, fastest }

// -----------------------------------------------------------------------------
// Panneau des propositions (maquette 80)
// -----------------------------------------------------------------------------

/// Panneau blanc pleine largeur : puces de tri, carte « RECOMMANDÉ » (la
/// première offre valide de l'ordre choisi), autres cartes crème avec
/// « Choisir ». Chaque offre a son propre compte à rebours (jauge + « 12 s ») ;
/// à l'expiration, seule sa carte se retire en s'animant. Une offre retirée
/// par l'API (expirée, annulée) sort de la même façon.
/// Occupe la hauteur donnée par le parent.
class DriverOffersSheet extends StatefulWidget {
  const DriverOffersSheet({
    super.key,
    required this.offers,
    required this.onSelect,
    this.onExpired,
    this.currency,
    this.scheduledLabel,
    this.selectingId,
  });

  /// Offres valides (non expirées).
  final List<DriverOffer> offers;
  final ValueChanged<DriverOffer> onSelect;

  /// Le compte à rebours d'une offre est arrivé à zéro.
  final ValueChanged<DriverOffer>? onExpired;

  /// Monnaie de la course (champ `currency`).
  final String? currency;

  /// Ex. « Course prévue le 01/12 à 08:30 » pour une course planifiée.
  final String? scheduledLabel;

  /// Offre en cours d'acceptation (bouton en chargement, autres désactivés).
  final String? selectingId;

  @override
  State<DriverOffersSheet> createState() => _DriverOffersSheetState();
}

class _DriverOffersSheetState extends State<DriverOffersSheet> {
  OfferSort _sort = OfferSort.price;

  /// Cartes affichées (clé de version), y compris celles qui sortent.
  final Map<String, DriverOffer> _shown = {};

  /// Cartes en cours de sortie (expirées ou retirées).
  final Set<String> _leaving = {};

  static const _chips = {
    OfferSort.price: 'Meilleur prix',
    OfferSort.rating: 'Meilleure note',
    OfferSort.fastest: 'Plus rapide',
  };

  @override
  void initState() {
    super.initState();
    for (final o in widget.offers) {
      _shown[o.key] = o;
    }
  }

  @override
  void didUpdateWidget(covariant DriverOffersSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    final live = {for (final o in widget.offers) o.key: o};
    for (final key in _shown.keys) {
      if (!live.containsKey(key)) _leaving.add(key);
    }
    live.forEach((key, offer) {
      _shown[key] = offer;
      _leaving.remove(key);
    });
  }

  List<DriverOffer> get _sorted {
    final list = [..._shown.values];
    switch (_sort) {
      case OfferSort.price:
        list.sort((a, b) => a.price.compareTo(b.price));
      case OfferSort.rating:
        list.sort((a, b) => b.rating.compareTo(a.rating));
      case OfferSort.fastest:
        list.sort((a, b) => a.arrivalMinutes.compareTo(b.arrivalMinutes));
    }
    return list;
  }

  void _choose(DriverOffer offer) {
    if (widget.selectingId != null || _leaving.contains(offer.key)) return;
    if (offer.isExpired) {
      _expire(offer);
      return;
    }
    widget.onSelect(offer);
  }

  void _expire(DriverOffer offer) {
    if (!mounted || _leaving.contains(offer.key)) return;
    setState(() => _leaving.add(offer.key));
    widget.onExpired?.call(offer);
  }

  void _gone(DriverOffer offer) {
    if (!mounted || !_leaving.contains(offer.key)) return;
    setState(() {
      _leaving.remove(offer.key);
      _shown.remove(offer.key);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    final offers = _sorted;
    final recommendedKey =
        offers.where((o) => !_leaving.contains(o.key)).firstOrNull?.key;

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        boxShadow: [
          BoxShadow(
              color: Color(0x1F000000), blurRadius: 20, offset: Offset(0, -4)),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: _buildChips()),
          if (widget.scheduledLabel != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
                child: Row(
                  children: [
                    const Icon(Icons.event_rounded,
                        size: 18, color: MooviColors2.action),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        widget.scheduledLabel!,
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
          if (offers.isEmpty)
            SliverToBoxAdapter(child: _buildSearching(bottom))
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(20, 4, 20, 6 + bottom),
              // Colonne à clés : chaque carte garde son compte à rebours
              // quand l'ordre de tri change.
              sliver: SliverToBoxAdapter(
                child: Column(
                  children: [
                    for (final offer in offers)
                      _OfferTile(
                        key: ValueKey(offer.key),
                        offer: offer,
                        currency: widget.currency,
                        recommended: offer.key == recommendedKey,
                        leaving: _leaving.contains(offer.key),
                        loading: widget.selectingId == offer.id,
                        disabled: widget.selectingId != null &&
                            widget.selectingId != offer.id,
                        onSelect: () => _choose(offer),
                        onExpired: () => _expire(offer),
                        onGone: () => _gone(offer),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChips() {
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: SizedBox(
        height: 44,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          children: [
            for (final entry in _chips.entries) ...[
              _SortChip(
                label: entry.value,
                selected: _sort == entry.key,
                onTap: () => setState(() => _sort = entry.key),
              ),
              const SizedBox(width: 10),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSearching(double bottom) {
    return Padding(
      padding: EdgeInsets.fromLTRB(28, 28, 28, 28 + bottom),
      child: const Column(
        children: [
          SizedBox(
            width: 30,
            height: 30,
            child: CircularProgressIndicator(
                strokeWidth: 2.6, color: MooviColors2.action),
          ),
          SizedBox(height: 16),
          Text(
            'Recherche de chauffeurs à proximité…',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: MooviColors2.brown,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'Les propositions des chauffeurs s\'afficheront ici.',
            textAlign: TextAlign.center,
            style: MooviText.muted,
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Widgets
// -----------------------------------------------------------------------------

/// Puce de tri : orange-rouge texte blanc si active, crème sinon.
class _SortChip extends StatelessWidget {
  const _SortChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? MooviColors2.action : MooviColors2.peachStrong,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? Colors.white : MooviColors2.brown,
            ),
          ),
        ),
      ),
    );
  }
}

/// Carte d'une offre avec entrée / sortie animées et compte à rebours
/// propre (jauge + secondes restantes).
class _OfferTile extends StatefulWidget {
  const _OfferTile({
    super.key,
    required this.offer,
    required this.currency,
    required this.recommended,
    required this.leaving,
    required this.loading,
    required this.disabled,
    required this.onSelect,
    required this.onExpired,
    required this.onGone,
  });

  final DriverOffer offer;
  final String? currency;
  final bool recommended;
  final bool leaving;
  final bool loading;
  final bool disabled;
  final VoidCallback onSelect;
  final VoidCallback onExpired;
  final VoidCallback onGone;

  @override
  State<_OfferTile> createState() => _OfferTileState();
}

class _OfferTileState extends State<_OfferTile> with TickerProviderStateMixin {
  /// 1 = carte visible, 0 = carte repliée.
  late final AnimationController _presence = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  /// Part du temps restant (1 → 0).
  late final AnimationController _countdown =
      AnimationController(vsync: this, value: 1);

  bool _expiredFired = false;

  @override
  void initState() {
    super.initState();
    _presence.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && widget.leaving) {
        widget.onGone();
      }
    });
    _countdown.addStatusListener((status) {
      if (status == AnimationStatus.dismissed) _fireExpired();
    });
    if (widget.leaving) {
      _presence.value = 0;
      Future.microtask(() {
        if (mounted) widget.onGone();
      });
    } else {
      _presence.forward();
    }
    _restartCountdown();
  }

  @override
  void didUpdateWidget(covariant _OfferTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.offer.expiresAt != widget.offer.expiresAt) {
      _restartCountdown();
    }
    if (widget.leaving != oldWidget.leaving) {
      widget.leaving ? _presence.reverse() : _presence.forward();
    }
  }

  void _restartCountdown() {
    _expiredFired = false;
    final expiresAt = widget.offer.expiresAt;
    if (expiresAt == null) {
      _countdown.value = 1;
      return;
    }
    final total = widget.offer.lifetime.inMilliseconds;
    final remaining = expiresAt.difference(DateTime.now());
    if (remaining <= Duration.zero || total <= 0) {
      _countdown.value = 0; // déclenche _fireExpired (différé)
      return;
    }
    _countdown.value = (remaining.inMilliseconds / total).clamp(0.0, 1.0);
    _countdown.animateBack(0, duration: remaining);
  }

  /// Toujours différé : peut survenir pendant une construction.
  void _fireExpired() {
    if (_expiredFired || widget.offer.expiresAt == null) return;
    _expiredFired = true;
    Future.microtask(() {
      if (mounted && !widget.leaving) widget.onExpired();
    });
  }

  @override
  void dispose() {
    _presence.dispose();
    _countdown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve =
        CurvedAnimation(parent: _presence, curve: Curves.easeOutCubic);
    final total = widget.offer.lifetime.inSeconds;
    return SizeTransition(
      sizeFactor: curve,
      alignment: Alignment.topCenter,
      child: FadeTransition(
        opacity: curve,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: _OfferCard(
            offer: widget.offer,
            currency: widget.currency,
            recommended: widget.recommended,
            loading: widget.loading,
            disabled: widget.disabled || widget.leaving,
            onSelect: widget.onSelect,
            footer: widget.offer.expiresAt == null
                ? null
                : AnimatedBuilder(
                    animation: _countdown,
                    builder: (_, __) {
                      final left = _countdown.value;
                      final seconds = (left * total).ceil();
                      return _CountdownBar(
                        progress: left,
                        label: '$seconds s',
                        urgent: seconds <= 5,
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }
}

/// Jauge du temps restant d'une offre.
class _CountdownBar extends StatelessWidget {
  const _CountdownBar({
    required this.progress,
    required this.label,
    required this.urgent,
  });

  final double progress;
  final String label;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    final color = urgent ? MooviColors2.action : MooviColors2.accent;
    return Semantics(
      label: 'Proposition valable encore $label',
      child: Row(
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: MooviColors2.peachStrong,
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 34,
            child: Text(
              label,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({
    required this.offer,
    required this.currency,
    required this.recommended,
    required this.onSelect,
    this.loading = false,
    this.disabled = false,
    this.footer,
  });

  final DriverOffer offer;
  final String? currency;
  final bool recommended;
  final bool loading;
  final bool disabled;
  final VoidCallback onSelect;

  /// Compte à rebours de l'offre.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final card = Container(
      margin: EdgeInsets.only(top: recommended ? 10 : 0),
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 16),
      decoration: BoxDecoration(
        color: recommended ? Colors.white : MooviColors2.peach,
        borderRadius: BorderRadius.circular(MooviShape.radiusLarge),
        border: recommended
            ? Border.all(color: MooviColors2.accent, width: 1.6)
            : null,
      ),
      child: Column(
        children: [
          _body(),
          if (footer != null) ...[
            const SizedBox(height: 14),
            footer!,
          ],
        ],
      ),
    );

    if (!recommended) return card;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        card,
        Positioned(
          top: 0,
          left: 18,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: MooviColors2.action,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text(
              'RECOMMANDÉ',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _body() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DriverPhoto(
          photoUrl: offer.photoUrl,
          badgeColor: offer.level.color,
          badgeIcon: offer.level.icon,
          badgeIconColor: offer.level.iconColor,
          size: 64,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          offer.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: MooviColors2.brown,
                          ),
                        ),
                        const SizedBox(height: 2),
                        _RatingLine(offer: offer),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      MoneyText(
                        amount: offer.price,
                        currency: currency,
                        fontSize: 22,
                      ),
                      Text(
                        'Arrivée : ${offer.arrivalMinutes} min',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: MooviColors2.action,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(Icons.directions_car_outlined,
                      size: 18, color: MooviColors2.action),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      offer.plate.isEmpty
                          ? offer.car
                          : '${offer.car} •\n${offer.plate}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.25,
                        fontWeight: FontWeight.w500,
                        color: MooviColors2.action,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _ChooseButton(
                    filled: recommended,
                    loading: loading,
                    onPressed: disabled ? null : onSelect,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _RatingLine extends StatelessWidget {
  const _RatingLine({required this.offer});

  final DriverOffer offer;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.star_rounded, size: 17, color: kRideStarColor),
        const SizedBox(width: 3),
        Text(
          offer.rating > 0 ? offer.rating.toStringAsFixed(1) : 'Nouveau',
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: MooviColors2.brown,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            offer.level.label,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12.5, color: MooviColors2.action),
          ),
        ),
      ],
    );
  }
}

/// « Choisir » : plein orange-rouge (recommandé) ou contour orange-rouge.
class _ChooseButton extends StatelessWidget {
  const _ChooseButton({
    required this.filled,
    required this.onPressed,
    this.loading = false,
  });

  final bool filled;
  final bool loading;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final fg = filled ? Colors.white : MooviColors2.action;
    final enabled = onPressed != null;
    return Opacity(
      opacity: enabled || loading ? 1 : 0.5,
      child: Material(
        color: filled ? MooviColors2.action : Colors.white,
        elevation: filled ? 3 : 0,
        shadowColor: MooviColors2.action.withValues(alpha: 0.45),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: filled
              ? BorderSide.none
              : const BorderSide(color: MooviColors2.action, width: 1.5),
        ),
        child: InkWell(
          onTap: loading ? null : onPressed,
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            height: 42,
            width: 104,
            child: Center(
              child: loading
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child:
                          CircularProgressIndicator(strokeWidth: 2, color: fg),
                    )
                  : Text(
                      'Choisir',
                      style: TextStyle(
                        color: fg,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
