import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../functions.dart';
import '../../services/api_client.dart';
import '../../services/driver_service.dart';
import '../../widgets/mobile_money_payment_sheet.dart';
import '../../widgets/moovi_scaffold.dart';
import 'ride_style.dart';

/// Mode de règlement choisi par le passager sur l'écran de fin de course.
enum _PayChoice { cash, mobileMoney }

/// Fin de course (maquette 16) : récapitulatif, montant à payer au
/// chauffeur, choix du règlement (espèces ou Mobile Money), confirmation dès
/// que la course est marquée payée (`ride:paid`), note du chauffeur.
///
/// Se ferme avec « Accueil » (pop) : la carte d'accueil se réinitialise.
class RideCompletedPage extends StatefulWidget {
  const RideCompletedPage({
    super.key,
    required this.rideId,
    required this.amount,
    required this.from,
    required this.to,
    this.distanceText = '',
    this.durationText = '',
    this.initialRide,
  });

  final String rideId;

  /// Montant restant dû au chauffeur (FCFA, après remise éventuelle).
  final int amount;
  final String from;
  final String to;
  final String distanceText;
  final String durationText;
  final Map<String, dynamic>? initialRide;

  @override
  State<RideCompletedPage> createState() => _RideCompletedPageState();
}

class _RideCompletedPageState extends State<RideCompletedPage> {
  StreamSubscription<Map<String, dynamic>>? _sub;
  bool _isPaid = false;
  int? _amountDue;
  int? _paidAmount;
  String? _paymentMethod;
  _PayChoice _choice = _PayChoice.cash;
  bool _paymentSheetOpen = false;

  int _rating = 0;
  bool _ratingSent = false;
  bool _ratingBusy = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialRide;
    if (initial != null) _apply(initial);
    // Paiement confirmé par le chauffeur (espèces) ou par PawaPay : `ride:paid`.
    _sub = DriverService.instance.streamRide(widget.rideId).listen((data) {
      if (!mounted) return;
      setState(() => _apply(data));
    }, onError: (_) {});
  }

  void _apply(Map<String, dynamic> data) {
    _isPaid = data['isPaid'] == true;
    _amountDue = asNum(data['amountDue'])?.round() ?? _amountDue;
    _paidAmount = asNum(data['paidAmount'])?.round();
    _paymentMethod = data['paymentMethod']?.toString();
    if (_isPaid && _paymentMethod != null) {
      _choice = _paymentMethod == 'cash' ? _PayChoice.cash : _PayChoice.mobileMoney;
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  int get _amount => _isPaid ? (_paidAmount ?? _amountDue ?? widget.amount) : (_amountDue ?? widget.amount);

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
      allowCash: false,
    );
    if (!mounted) return;
    setState(() {
      _paymentSheetOpen = false;
      if (paid == true) _isPaid = true;
    });
  }

  Future<void> _goHome() async {
    if (!_isPaid) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Paiement non confirmé'),
          content: Text(_choice == _PayChoice.cash
              ? 'Le chauffeur n\'a pas encore confirmé la réception des espèces. '
                  'Revenir quand même à l\'accueil ?'
              : 'Le paiement Mobile Money n\'est pas encore confirmé. '
                  'Revenir quand même à l\'accueil ?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Rester'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Accueil'),
            ),
          ],
        ),
      );
      if (leave != true || !mounted) return;
    }
    Navigator.of(context).pop();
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
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goHome();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 4),
              const Text(
                'MOOVI',
                style: TextStyle(
                  color: RideColors.orange,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.5,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                child: Row(
                  children: [
                    Material(
                      color: RideColors.orange,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _goHome,
                        child: const SizedBox(
                          width: 34,
                          height: 34,
                          child: Icon(Icons.arrow_back_rounded, color: Colors.white, size: 20),
                        ),
                      ),
                    ),
                    const Expanded(
                      child: Text(
                        'Fin de la course',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                          color: RideColors.brown,
                        ),
                      ),
                    ),
                    const SizedBox(width: 34),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(28, 10, 28, 20),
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
                      _AmountCard(amount: _amount, paid: _isPaid),
                      const SizedBox(height: 22),
                      _PaymentMethodCard(
                        icon: Icons.payments_outlined,
                        title: 'Paiement en cash',
                        subtitle: _isPaid && _choice == _PayChoice.cash
                            ? 'Encaissé par le chauffeur'
                            : 'Réglez directement le chauffeur',
                        selected: _choice == _PayChoice.cash,
                        onTap: _isPaid
                            ? null
                            : () => setState(() => _choice = _PayChoice.cash),
                      ),
                      if (!_isPaid || _choice == _PayChoice.mobileMoney) ...[
                        const SizedBox(height: 14),
                        _PaymentMethodCard(
                          icon: Icons.phone_iphone_rounded,
                          title: 'Mobile Money',
                          subtitle: _isPaid
                              ? 'Réglé depuis votre téléphone'
                              : 'Airtel Money ou Moov Money',
                          selected: _choice == _PayChoice.mobileMoney,
                          onTap: _isPaid ? null : _payWithMobileMoney,
                        ),
                      ],
                      const SizedBox(height: 22),
                      if (_isPaid)
                        const _PaidBanner()
                      else
                        _WaitingBanner(
                          text: _choice == _PayChoice.cash
                              ? 'Remettez ${formatFcfa(_amount)} FCFA au chauffeur : il confirme la réception.'
                              : 'Validez le paiement sur votre téléphone, ou touchez « Mobile Money » pour réessayer.',
                        ),
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          'Commission plateforme : ${(kMooviCommissionRate * 100).round()} %',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.black87,
                          ),
                        ),
                      ),
                      if (_isPaid) ...[
                        const SizedBox(height: 18),
                        _RatingRow(
                          rating: _rating,
                          sent: _ratingSent,
                          busy: _ratingBusy,
                          onRate: _rate,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 8, 0, 16),
                child: SizedBox(
                  width: 150,
                  height: 46,
                  child: ElevatedButton(
                    onPressed: _goHome,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: RideColors.dark,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                      elevation: 0,
                    ),
                    child: const Text(
                      'Accueil',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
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
}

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
        borderRadius: BorderRadius.circular(30),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFC57A), MooviGradient.end, MooviGradient.start],
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // Illustration : silhouette de ville sur le dégradé.
          Positioned(
            left: -10,
            right: -10,
            top: 14,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final s in const [64.0, 92.0, 76.0, 110.0, 70.0, 88.0])
                  Icon(
                    Icons.location_city_rounded,
                    size: s,
                    color: Colors.white.withValues(alpha: 0.22),
                  ),
              ],
            ),
          ),
          Positioned(
            left: 14,
            right: 14,
            bottom: 18,
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: RideColors.orange,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.route_rounded, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'ITINÉRAIRE',
                          style: TextStyle(
                            fontSize: 10.5,
                            letterSpacing: 0.6,
                            fontWeight: FontWeight.w600,
                            color: RideColors.brownLabel,
                          ),
                        ),
                        Text(
                          '${shortAddress(from)} → ${shortAddress(to)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: RideColors.brown,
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
                            color: RideColors.brownMid,
                          ),
                        ),
                      if (durationText.isNotEmpty)
                        Text(
                          durationText,
                          style: const TextStyle(fontSize: 11, color: RideColors.brownLabel),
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
  const _AmountCard({required this.amount, required this.paid});
  final int amount;
  final bool paid;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 16),
      decoration: BoxDecoration(
        color: RideColors.cream,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Column(
        children: [
          Text(
            paid ? 'Montant réglé au chauffeur' : 'Montant à payer au chauffeur',
            style: const TextStyle(fontSize: 15, color: RideColors.brownMid),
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
                  formatFcfa(amount),
                  style: const TextStyle(
                    fontSize: 44,
                    fontWeight: FontWeight.w800,
                    color: RideColors.brown,
                  ),
                ),
                const SizedBox(width: 6),
                const Text(
                  'FCFA',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: RideColors.brownMid,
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
    required this.title,
    required this.subtitle,
    required this.selected,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(30),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(30),
        child: Ink(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(
              color: selected ? RideColors.brownMid.withValues(alpha: 0.35) : const Color(0xFFF1E6DA),
              width: 2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.06),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFD60A),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, color: RideColors.brown, size: 30),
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
                        color: RideColors.brown,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(fontSize: 13, color: RideColors.brownMid),
                    ),
                  ],
                ),
              ),
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: selected ? RideColors.brownMid : Colors.transparent,
                  shape: BoxShape.circle,
                  border: selected
                      ? null
                      : Border.all(color: const Color(0xFFE2D2C1), width: 2),
                ),
                child: selected
                    ? const Icon(Icons.check_rounded, color: Colors.white, size: 15)
                    : null,
              ),
            ],
          ),
        ),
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
        color: RideColors.cream,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFFD9B8)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: RideColors.success.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.verified_rounded, color: RideColors.success, size: 22),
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
                    color: RideColors.brown,
                  ),
                ),
                Text(
                  'Merci pour votre course',
                  style: TextStyle(fontSize: 12, color: RideColors.brownMid),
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
        color: RideColors.creamLight,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFFFD9B8)),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 34,
            height: 34,
            child: Padding(
              padding: EdgeInsets.all(7),
              child: CircularProgressIndicator(strokeWidth: 2.4, color: RideColors.orange),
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
                    color: RideColors.brown,
                  ),
                ),
                Text(
                  text,
                  style: const TextStyle(fontSize: 12, color: RideColors.brownMid),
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
            color: RideColors.brown,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: sent || busy ? null : () => onRate(i),
                icon: Icon(
                  i <= rating ? Icons.star_rounded : Icons.star_border_rounded,
                  color: RideColors.star,
                  size: 30,
                ),
              ),
          ],
        ),
      ],
    );
  }
}
