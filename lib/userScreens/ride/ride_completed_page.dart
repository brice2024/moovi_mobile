import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../driversScreens/wallet/moovi_format.dart' show formatRate;
import '../../functions.dart';
import '../../services/api_client.dart';
import '../../services/driver_service.dart';
import '../../services/pawapay_service.dart';
import '../../theme/moovi_countries.dart';
import '../../theme/moovi_tokens.dart';
import '../../widgets/mobile_money_payment_sheet.dart';
import 'ride_cards.dart';
import 'ride_style.dart';

/// Mode de règlement choisi par le passager sur l'écran de fin de course.
enum _PayChoice { cash, mobileMoney }

/// Illustration de l'en-tête (placeholder dessiné pour Moovi, à remplacer
/// par une photo sous licence en gardant le même chemin).
const String kRideEndCityAsset = 'assets/images/ride_end_city.png';

/// Ouvre la fin de course (maquette 88) en feuille blanche par-dessus la
/// carte du suivi. Renvoie true quand le passager choisit « Accueil ».
Future<bool?> showRideCompletedSheet(
  BuildContext context, {
  required String rideId,
  required int amount,
  required String from,
  required String to,
  String? currency,
  String distanceText = '',
  String durationText = '',
  Map<String, dynamic>? initialRide,
  ValueListenable<Map<String, dynamic>>? rideUpdates,
}) {
  return Navigator.of(context).push<bool>(PageRouteBuilder<bool>(
    opaque: false,
    transitionDuration: const Duration(milliseconds: 320),
    reverseTransitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (_, __, ___) => RideCompletedPage(
      rideId: rideId,
      amount: amount,
      currency: currency,
      from: from,
      to: to,
      distanceText: distanceText,
      durationText: durationText,
      initialRide: initialRide,
      rideUpdates: rideUpdates,
    ),
    transitionsBuilder: (_, animation, __, child) => SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero)
          .chain(CurveTween(curve: Curves.easeOutCubic))
          .animate(animation),
      child: child,
    ),
  ));
}

/// Fin de course (maquette 88) : itinéraire sur une illustration de ville,
/// montant à payer au chauffeur, règlement en espèces (ou Mobile Money là où
/// il existe), confirmation dès que la course est payée (`ride:paid`), note
/// du chauffeur, commission plateforme.
///
/// Se ferme avec le bouton retour (retour au suivi, résultat null) ou
/// « Accueil » (résultat true).
class RideCompletedPage extends StatefulWidget {
  const RideCompletedPage({
    super.key,
    required this.rideId,
    required this.amount,
    required this.from,
    required this.to,
    this.currency,
    this.distanceText = '',
    this.durationText = '',
    this.initialRide,
    this.rideUpdates,
  });

  final String rideId;

  /// Montant restant dû au chauffeur (entier, après remise éventuelle).
  final int amount;

  /// Monnaie de la course (champ `currency`).
  final String? currency;
  final String from;
  final String to;
  final String distanceText;
  final String durationText;
  final Map<String, dynamic>? initialRide;

  /// Mises à jour de la course fournies par l'écran de suivi ; sans elles,
  /// la page suit la course elle-même.
  final ValueListenable<Map<String, dynamic>>? rideUpdates;

  @override
  State<RideCompletedPage> createState() => _RideCompletedPageState();
}

class _RideCompletedPageState extends State<RideCompletedPage> {
  StreamSubscription<Map<String, dynamic>>? _sub;
  Map<String, dynamic> _ride = const {};
  bool _isPaid = false;
  int? _amountDue;
  int? _paidAmount;
  String? _paymentMethod;
  _PayChoice _choice = _PayChoice.cash;
  bool _paymentSheetOpen = false;

  int _rating = 0;
  bool _ratingSent = false;
  bool _ratingBusy = false;

  /// Course sponsorisée : confirmation du passager en cours / faite ici.
  bool _confirming = false;
  bool _confirmedNow = false;

  @override
  void initState() {
    super.initState();
    // Pays / opérateurs où l'API accepte le règlement d'une course : masque
    // Mobile Money s'il n'est pas proposé dans le pays de la course.
    PawaPayService.instance.loadConfiguration(ridePayment: true).then((_) {
      if (mounted) setState(() {});
    });
    final initial = widget.initialRide;
    if (initial != null) _apply(initial);
    final updates = widget.rideUpdates;
    if (updates != null) {
      if (updates.value.isNotEmpty) _apply(updates.value);
      updates.addListener(_onUpdate);
    } else {
      // Paiement confirmé par le chauffeur (espèces) ou par PawaPay : `ride:paid`.
      _sub = DriverService.instance.streamRide(widget.rideId).listen((data) {
        if (!mounted) return;
        setState(() => _apply(data));
      }, onError: (_) {});
    }
  }

  void _onUpdate() {
    final data = widget.rideUpdates?.value;
    if (!mounted || data == null || data.isEmpty) return;
    setState(() => _apply(data));
  }

  void _apply(Map<String, dynamic> data) {
    _ride = data;
    _isPaid = data['isPaid'] == true;
    _amountDue = asNum(data['amountDue'])?.round() ?? _amountDue;
    _paidAmount = asNum(data['paidAmount'])?.round();
    _paymentMethod = data['paymentMethod']?.toString();
    if (_isPaid && _paymentMethod != null) {
      _choice =
          _paymentMethod == 'cash' ? _PayChoice.cash : _PayChoice.mobileMoney;
    }
  }

  @override
  void dispose() {
    widget.rideUpdates?.removeListener(_onUpdate);
    _sub?.cancel();
    super.dispose();
  }

  int get _amount => _isPaid
      ? (_paidAmount ?? _amountDue ?? widget.amount)
      : (_amountDue ?? widget.amount);

  String? get _currency => _ride['currency']?.toString() ?? widget.currency;

  /// Course entièrement prise en charge par Moovi (course gratuite du
  /// parrainage, réduction) : le chauffeur confirme seulement la fin.
  bool get _offered => !_isPaid && _amount <= 0;

  /// Moovi Free Ride (code sponsorisé) : le passager confirme la course,
  /// condition du versement au chauffeur par Moovi.
  bool get _sponsored => _ride['sponsored'] == true;

  /// Taux de commission Moovi de la course, null si rien n'est prélevé
  /// (mois gratuit des chauffeurs, `commissionFree`).
  double? get _commissionRate {
    if (_ride['commissionFree'] == true) return null;
    final rate = asNum(_ride['commissionRate'])?.toDouble();
    return rate != null && rate > 0 ? rate : kMooviCommissionRate;
  }

  bool get _sponsoredConfirmed =>
      _confirmedNow || _ride['sponsoredConfirmed'] == true;

  Future<void> _confirmSponsored() async {
    if (_confirming || _sponsoredConfirmed) return;
    setState(() => _confirming = true);
    try {
      final ride = await confirmSponsoredRide(widget.rideId);
      if (!mounted) return;
      setState(() {
        _confirmedNow = true;
        if (ride != null) _apply(ride);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errorMessage(e))));
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  /// Pays de la course (champ `country`, ISO alpha-3).
  String? get _countryCode => _ride['country']?.toString();

  /// Mobile Money : absent des pays qui n'en ont pas (table des pays Moovi,
  /// ex. Maroc : espèces uniquement) et de ceux non proposés par l'API.
  bool get _mobileMoneyAvailable {
    final currency = (_currency ?? currentCurrency()).toUpperCase();
    final country =
        countryForCode(_countryCode) ?? countryForCurrency(currency);
    if (country != null && !country.mobileMoney) return false;
    return rideMobileMoneyCountry(
            countryCode: _countryCode, currency: currency) !=
        null;
  }

  Future<void> _payWithMobileMoney() async {
    if (_isPaid || _paymentSheetOpen) return;
    setState(() {
      _choice = _PayChoice.mobileMoney;
      _paymentSheetOpen = true;
    });
    final paid = await showMobileMoneyPaymentSheet(
      context: context,
      rideId: widget.rideId,
      amount: _amount,
      departureAddress: widget.from,
      destinationAddress: widget.to,
      countryCode: _countryCode,
      currency: _currency,
      allowCash: false,
    );
    if (!mounted) return;
    setState(() {
      _paymentSheetOpen = false;
      if (paid == true) _isPaid = true;
    });
  }

  Future<void> _goHome() async {
    if (_sponsored ? !_sponsoredConfirmed : !_isPaid) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          title: Text(
              _sponsored ? 'Course non confirmée' : 'Paiement non confirmé',
              style: MooviText.heading),
          content: Text(
            _sponsored
                ? 'Sans votre confirmation, Moovi ne peut pas payer votre '
                    'chauffeur. Revenir quand même à l\'accueil ?'
                : _offered
                    ? 'Le chauffeur n\'a pas encore confirmé la fin de la course. '
                        'Revenir quand même à l\'accueil ?'
                    : _choice == _PayChoice.cash
                        ? 'Le chauffeur n\'a pas encore confirmé la réception des espèces. '
                            'Revenir quand même à l\'accueil ?'
                        : 'Le paiement Mobile Money n\'est pas encore confirmé. '
                            'Revenir quand même à l\'accueil ?',
            style: MooviText.body,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Rester',
                  style: TextStyle(color: MooviColors2.textGrey)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Accueil',
                  style: TextStyle(
                      color: MooviColors2.action, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
      if (leave != true || !mounted) return;
    }
    Navigator.of(context).pop(true);
  }

  Future<void> _rate(int score) async {
    if (_ratingSent || _ratingBusy) return;
    setState(() {
      _rating = score;
      _ratingBusy = true;
    });
    try {
      await DriverService.instance.rateRide(widget.rideId, score: score);
      if (!mounted) return;
      setState(() => _ratingSent = true);
    } on ApiException catch (e) {
      if (!mounted) return;
      // Déjà notée : on considère la note comme envoyée.
      if (e.statusCode == 409) {
        setState(() => _ratingSent = true);
      } else {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errorMessage(e))));
    } finally {
      if (mounted) setState(() => _ratingBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final top = media.padding.top;
    final bottom = media.padding.bottom;
    // Course offerte par Moovi (montant dû nul) : rien à payer en Mobile Money.
    final mobileMoney = _mobileMoneyAvailable && !_offered;
    final showMobileMoney =
        mobileMoney && (!_isPaid || _choice == _PayChoice.mobileMoney);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Positioned(
            top: top + 8,
            left: 16,
            child: RoundBackButton(
              onTap: () => Navigator.of(context).pop(),
              tooltip: 'Retour au suivi',
            ),
          ),
          Positioned.fill(
            top: top + 60,
            child: Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
                boxShadow: [
                  BoxShadow(
                      color: Color(0x26000000),
                      blurRadius: 24,
                      offset: Offset(0, -4)),
                ],
              ),
              child: Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 22, 20, 6),
                    child: Text(
                      'Fin de la course',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: MooviColors2.brown,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Header(
                            from: widget.from,
                            to: widget.to,
                            distanceText: widget.distanceText,
                            durationText: widget.durationText,
                          ),
                          const SizedBox(height: 18),
                          _AmountCard(
                            amount: _amount,
                            currency: _currency,
                            paid: _isPaid,
                          ),
                          const SizedBox(height: 18),
                          if (_sponsored)
                            _SponsoredCard(
                              confirmed: _sponsoredConfirmed,
                              busy: _confirming,
                              onConfirm: _confirmSponsored,
                            )
                          else ...[
                            _PaymentMethodCard(
                              icon: Icons.payments_outlined,
                              iconBackground: MooviColors2.yellowChip,
                              title: 'Paiement en cash',
                              subtitle: _isPaid && _choice == _PayChoice.cash
                                  ? 'Encaissé par le chauffeur'
                                  : 'Réglez directement le chauffeur',
                              selected: _choice == _PayChoice.cash,
                              onTap: _isPaid || !mobileMoney
                                  ? null
                                  : () =>
                                      setState(() => _choice = _PayChoice.cash),
                            ),
                            if (showMobileMoney) ...[
                              const SizedBox(height: 12),
                              _PaymentMethodCard(
                                icon: Icons.phone_iphone_rounded,
                                iconBackground: MooviColors2.peachStrong,
                                title: 'Mobile Money',
                                subtitle: _isPaid
                                    ? 'Réglé depuis votre téléphone'
                                    : 'Payez depuis votre téléphone',
                                selected: _choice == _PayChoice.mobileMoney,
                                onTap: _isPaid ? null : _payWithMobileMoney,
                              ),
                            ],
                            const SizedBox(height: 18),
                            if (_isPaid)
                              const _PaidBanner()
                            else
                              _WaitingBanner(
                                text: _offered
                                    ? 'Course offerte par Moovi : rien à payer. '
                                        'Le chauffeur confirme la fin de la course.'
                                    : _choice == _PayChoice.cash
                                        ? 'Remettez ${formatMoney(_amount, currency: _currency)} '
                                            'au chauffeur : il confirme la réception.'
                                        : 'Validez le paiement sur votre téléphone, ou '
                                            'touchez « Mobile Money » pour réessayer.',
                              ),
                            if (_commissionRate case final rate?) ...[
                              const SizedBox(height: 6),
                              Align(
                                alignment: Alignment.centerRight,
                                child: Text(
                                  'Commission plateforme : ${formatRate(rate)}',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: MooviColors2.ink,
                                  ),
                                ),
                              ),
                            ],
                          ],
                          // Course terminée : on invite à noter le chauffeur
                          // (l'API accepte la note dès `completed`).
                          const SizedBox(height: 14),
                          _RatingRow(
                            rating: _rating,
                            sent: _ratingSent,
                            busy: _ratingBusy,
                            onRate: _rate,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(0, 6, 0, 14 + bottom),
                    child: SizedBox(
                      width: 150,
                      height: 46,
                      child: ElevatedButton(
                        onPressed: _goHome,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: MooviColors2.navy,
                          foregroundColor: Colors.white,
                          shape: const StadiumBorder(),
                          elevation: 0,
                        ),
                        child: const Text(
                          'Accueil',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Illustration de ville avec l'encart ITINÉRAIRE.
class _Header extends StatelessWidget {
  const _Header({
    required this.from,
    required this.to,
    required this.distanceText,
    required this.durationText,
  });

  final String from;
  final String to;
  final String distanceText;
  final String durationText;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 190,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        color: MooviColors2.peach,
        boxShadow: const [
          BoxShadow(
              color: Color(0x26000000), blurRadius: 18, offset: Offset(0, 8)),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            kRideEndCityAsset,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [MooviColors2.peachStrong, MooviColors2.soft],
                ),
              ),
            ),
          ),
          Positioned(
            left: 14,
            right: 14,
            bottom: 16,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(MooviShape.radius),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: MooviColors2.accent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.route_rounded,
                        color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ITINÉRAIRE',
                          style: TextStyle(
                            fontSize: 10.5,
                            letterSpacing: 0.8,
                            fontWeight: FontWeight.w600,
                            color: MooviColors2.brown.withValues(alpha: 0.8),
                          ),
                        ),
                        Text(
                          '${shortAddress(from)} → ${shortAddress(to)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: MooviColors2.brown,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (distanceText.isNotEmpty)
                        Text(
                          distanceText,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: MooviColors2.brown,
                          ),
                        ),
                      if (durationText.isNotEmpty)
                        Text(
                          durationText,
                          style: const TextStyle(
                              fontSize: 11, color: MooviColors2.textGrey),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AmountCard extends StatelessWidget {
  const _AmountCard({
    required this.amount,
    required this.currency,
    required this.paid,
  });

  final int amount;
  final String? currency;
  final bool paid;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 16),
      decoration: BoxDecoration(
        color: MooviColors2.peachCard,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Column(
        children: [
          Text(
            paid
                ? 'Montant réglé au chauffeur'
                : 'Montant à payer au chauffeur',
            style: const TextStyle(fontSize: 15, color: MooviColors2.brown),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  formatAmount(amount),
                  style: const TextStyle(
                    fontSize: 44,
                    fontWeight: FontWeight.w800,
                    color: MooviColors2.brown,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  currencyLabel(currency),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: MooviColors2.brown,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PaymentMethodCard extends StatelessWidget {
  const _PaymentMethodCard({
    required this.icon,
    required this.iconBackground,
    required this.title,
    required this.subtitle,
    required this.selected,
    this.onTap,
  });

  final IconData icon;
  final Color iconBackground;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(28),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(28),
        child: Ink(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: selected ? MooviColors2.peachStrong : MooviColors2.border,
              width: 2,
            ),
            boxShadow: MooviShape.softShadow,
          ),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: iconBackground,
                  borderRadius: BorderRadius.circular(MooviShape.radius),
                ),
                child: Icon(icon, color: MooviColors2.brown, size: 30),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: MooviColors2.brown,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                          fontSize: 13, color: MooviColors2.brown),
                    ),
                  ],
                ),
              ),
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: selected ? MooviColors2.brown : Colors.transparent,
                  shape: BoxShape.circle,
                  border: selected
                      ? null
                      : Border.all(color: MooviColors2.border, width: 2),
                ),
                child: selected
                    ? const Icon(Icons.check_rounded,
                        color: Colors.white, size: 15)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Course sponsorisée par Moovi : rien à payer ; le passager confirme la
/// course (condition du versement au chauffeur).
class _SponsoredCard extends StatelessWidget {
  const _SponsoredCard({
    required this.confirmed,
    required this.busy,
    required this.onConfirm,
  });

  final bool confirmed;
  final bool busy;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: MooviColors2.peach,
        borderRadius: BorderRadius.circular(MooviShape.radius),
        border: Border.all(color: MooviColors2.peachStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: MooviColors2.success.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                    confirmed
                        ? Icons.verified_rounded
                        : Icons.card_giftcard_rounded,
                    color: MooviColors2.success,
                    size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Course sponsorisée par Moovi',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: MooviColors2.brown,
                      ),
                    ),
                    Text(
                      confirmed
                          ? 'Merci, course confirmée. Vous n\'avez rien à payer.'
                          : 'Vous n\'avez rien à payer. Confirmez que la course a '
                              'bien eu lieu : Moovi pourra payer votre chauffeur.',
                      style: const TextStyle(
                          fontSize: 12, color: MooviColors2.brown),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!confirmed) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 44,
              child: ElevatedButton(
                key: const ValueKey('confirm-sponsored-ride'),
                onPressed: busy ? null : onConfirm,
                style: ElevatedButton.styleFrom(
                  backgroundColor: MooviColors2.action,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                  elevation: 0,
                ),
                child: busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Text(
                        'Confirmer la course',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600),
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PaidBanner extends StatelessWidget {
  const _PaidBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: MooviColors2.peach,
        borderRadius: BorderRadius.circular(MooviShape.radius),
        border: Border.all(color: MooviColors2.peachStrong),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: MooviColors2.success.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.verified_rounded,
                color: MooviColors2.success, size: 22),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Paiement confirmé',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: MooviColors2.brown,
                  ),
                ),
                Text(
                  'Merci pour votre course',
                  style: TextStyle(fontSize: 12, color: MooviColors2.brown),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WaitingBanner extends StatelessWidget {
  const _WaitingBanner({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: MooviColors2.peach,
        borderRadius: BorderRadius.circular(MooviShape.radius),
        border: Border.all(color: MooviColors2.peachStrong),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 36,
            height: 36,
            child: Padding(
              padding: EdgeInsets.all(8),
              child: CircularProgressIndicator(
                  strokeWidth: 2.4, color: MooviColors2.action),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'En attente de confirmation',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: MooviColors2.brown,
                  ),
                ),
                Text(
                  text,
                  style:
                      const TextStyle(fontSize: 12, color: MooviColors2.brown),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Note du chauffeur (1 à 5), envoyée une seule fois.
class _RatingRow extends StatelessWidget {
  const _RatingRow({
    required this.rating,
    required this.sent,
    required this.busy,
    required this.onRate,
  });

  final int rating;
  final bool sent;
  final bool busy;
  final ValueChanged<int> onRate;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          sent ? 'Merci pour votre note !' : 'Notez votre chauffeur',
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: MooviColors2.brown,
          ),
        ),
        const SizedBox(height: 2),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: '$i étoile${i > 1 ? 's' : ''}',
                onPressed: sent || busy ? null : () => onRate(i),
                icon: Icon(
                  i <= rating ? Icons.star_rounded : Icons.star_border_rounded,
                  color: kRideStarColor,
                  size: 32,
                ),
              ),
          ],
        ),
      ],
    );
  }
}
