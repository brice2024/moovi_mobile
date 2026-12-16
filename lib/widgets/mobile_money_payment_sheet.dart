import 'dart:async';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/pawapay_service.dart';
import '../services/ride_payment_service.dart';
import '../services/session.dart';
import '../theme/moovi_countries.dart';

/// Couleurs du parcours course (maquettes 11 à 16).
const _accent = Color(0xFFFF8A00);
const _ink = Color(0xFF452800);
const _inkSoft = Color(0xFF8C4A00);
const _cream = Color(0xFFFFE9D6);

/// Pays Mobile Money où régler une course : pays de la course (`country`),
/// sinon le seul pays Moovi de sa monnaie (ex. XAF → Gabon), sinon le pays
/// du numéro de l'utilisateur s'il règle dans la même monnaie.
///
/// Null quand le pays n'a pas de Mobile Money (Maroc), quand l'API / PawaPay
/// ne le proposent pas ou quand sa monnaie n'est pas celle de la course
/// (l'API refuserait le paiement).
PawaPayCountry? rideMobileMoneyCountry({String? countryCode, String? currency}) {
  final code = (currency ?? '').trim().toUpperCase();
  var moovi = countryForCode(countryCode);
  if (moovi == null && code.isNotEmpty) {
    final sameCurrency =
        kMooviCountries.where((c) => c.currency == code).toList();
    if (sameCurrency.length == 1) moovi = sameCurrency.first;
  }
  if (moovi == null) {
    final mine = countryForPhone(AppSession.instance.currentUser?.phoneNumber);
    if (mine != null && (code.isEmpty || mine.currency == code)) moovi = mine;
  }
  if (moovi == null || !moovi.mobileMoney) return null;
  final country = PawaPayService.countryFor(moovi.iso3);
  if (country == null || country.operators.isEmpty) return null;
  if (code.isNotEmpty && country.currency.toUpperCase() != code) return null;
  return country;
}

/// Feuille de règlement d'une course par Mobile Money (PawaPay via l'API),
/// dans le pays de la course : opérateurs de ce pays
/// (`GET /api/payments/mobile-money/countries`), indicatif et monnaie de la
/// course. Espèces en plus si [allowCash]. Renvoie true quand le paiement est
/// confirmé.
///
/// [countryCode] : champ `country` de la course (ISO alpha-3) ;
/// [currency] : champ `currency` de la course (XOF, XAF…).
Future<bool?> showMobileMoneyPaymentSheet({
  required BuildContext context,
  required String rideId,
  required int amount,
  required String departureAddress,
  required String destinationAddress,
  String? countryCode,
  String? currency,
  String? defaultPhone,
  bool allowCash = true,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (_) => MobileMoneyPaymentSheet(
      rideId: rideId,
      amount: amount,
      departureAddress: departureAddress,
      destinationAddress: destinationAddress,
      countryCode: countryCode,
      currency: currency,
      defaultPhone: defaultPhone,
      allowCash: allowCash,
    ),
  );
}

class MobileMoneyPaymentSheet extends StatefulWidget {
  final String rideId;
  final int amount;
  final String departureAddress;
  final String destinationAddress;

  /// Pays de la course (ISO alpha-3, ex. TGO) ; déduit sinon de la monnaie
  /// ou du numéro de l'utilisateur.
  final String? countryCode;

  /// Monnaie de la course (XOF, XAF…).
  final String? currency;
  final String? defaultPhone;

  /// Propose aussi le règlement en espèces.
  final bool allowCash;

  const MobileMoneyPaymentSheet({
    super.key,
    required this.rideId,
    required this.amount,
    required this.departureAddress,
    required this.destinationAddress,
    this.countryCode,
    this.currency,
    this.defaultPhone,
    this.allowCash = true,
  });

  @override
  State<MobileMoneyPaymentSheet> createState() => _MobileMoneyPaymentSheetState();
}

class _MobileMoneyPaymentSheetState extends State<MobileMoneyPaymentSheet> {
  final _phoneController = TextEditingController();

  /// Pays Mobile Money de la course (null : indisponible, ex. Maroc).
  PawaPayCountry? _country;
  PawaPayOperator? _operator;

  /// Opérateur choisi par le passager : la saisie du numéro ne le remplace
  /// plus (la détection d'après le préfixe ne fait que présélectionner).
  bool _operatorPicked = false;

  /// Espèces choisies (si [MobileMoneyPaymentSheet.allowCash]).
  bool _cash = false;

  // États du flux de paiement
  bool _loadingConfig = true;
  bool _isLoading = false;
  bool _isPolling = false;
  String? _transactionId;
  String? _statusMessage;
  String? _errorMessage;
  bool _isSuccess = false;

  StreamSubscription<RidePaymentStatus>? _pollingSubscription;

  String? get _currency => widget.currency ?? _country?.currency;
  String _money(num amount) => formatMoney(amount, currency: _currency);

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _pollingSubscription?.cancel();
    _phoneController.dispose();
    super.dispose();
  }

  /// Opérateurs acceptés par l'API pour régler une course, puis pays de la
  /// course et numéro proposé (celui de l'utilisateur s'il est de ce pays).
  Future<void> _init() async {
    await PawaPayService.instance.loadConfiguration(ridePayment: true);
    if (!mounted) return;
    final country = rideMobileMoneyCountry(
        countryCode: widget.countryCode, currency: widget.currency);
    final userPhone =
        widget.defaultPhone ?? AppSession.instance.currentUser?.phoneNumber ?? '';
    setState(() {
      _loadingConfig = false;
      _country = country;
      if (country == null) {
        _cash = widget.allowCash;
        return;
      }
      if (userPhone.isNotEmpty &&
          countryForPhone(userPhone)?.iso3 == country.code) {
        _phoneController.text = PawaPayService.localDigits(userPhone, country);
      }
      _operator = PawaPayService.detectOperator(country, _phoneController.text) ??
          country.operators.firstOrNull;
    });
  }

  void _onPhoneChanged(String value) {
    final country = _country;
    setState(() {
      _errorMessage = null;
      if (country != null && !_operatorPicked) {
        _operator = PawaPayService.detectOperator(country, value) ?? _operator;
      }
    });
  }

  /// Numéro national sans indicatif ni 0 initial (préfixe de ligne au Gabon).
  String _nationalNumber(PawaPayCountry country) =>
      PawaPayService.localDigits(_phoneController.text, country)
          .replaceFirst(RegExp(r'^0+'), '');

  Future<void> _handlePayment() async {
    setState(() {
      _errorMessage = null;
    });

    // Cas Espèces : c'est le chauffeur qui confirme l'encaissement dans son
    // application (l'API prélève alors la commission sur son portefeuille).
    if (_cash) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Remettez ${_money(widget.amount)} en espèces au chauffeur. Il confirmera l\'encaissement.'),
        ),
      );
      Navigator.pop(context, false);
      return;
    }

    final country = _country;
    final operator = _operator;
    if (country == null || operator == null) return;

    // Mobile Money du pays de la course via PawaPay
    final national = _nationalNumber(country);
    if (national.length < 6) {
      setState(() => _errorMessage = 'Veuillez saisir votre numéro Mobile Money');
      return;
    }

    setState(() {
      _isLoading = true;
      _statusMessage = 'Envoi de la demande de paiement...';
    });

    final result = await RidePaymentService.instance.initiatePayment(
      rideId: widget.rideId,
      phoneNumber: '${country.dialCode}$national',
      operatorCode: operator.code,
      country: country.code,
    );

    if (!mounted) return;

    // Course entièrement prise en charge par Moovi (promotion / crédits).
    if (result.success && result.alreadySettled) {
      setState(() {
        _isLoading = false;
        _isSuccess = true;
      });
      await Future.delayed(const Duration(milliseconds: 1500));
      if (mounted) Navigator.pop(context, true);
      return;
    }

    if (!result.success || result.depositId == null) {
      setState(() {
        _isLoading = false;
        _errorMessage = result.errorMessage ?? result.message ?? 'Échec de l\'envoi de la demande de paiement.';
      });
      return;
    }

    // Demande envoyée, attente de confirmation du client (saisie du PIN sur mobile)
    final txId = result.depositId!;
    setState(() {
      _isLoading = false;
      _isPolling = true;
      _transactionId = txId;
      _statusMessage = result.message ??
          'Une demande de débit de ${_money(widget.amount)} a été envoyée sur votre téléphone.\nConfirmez en saisissant votre code PIN.';
    });

    // Lancement du polling de statut
    _pollingSubscription = RidePaymentService.instance
        .pollStatus(
          depositId: txId,
          interval: const Duration(seconds: 4),
          maxAttempts: 25,
        )
        .listen((statusResult) async {
          if (!mounted) return;

          if (statusResult.isRefunded) {
            _pollingSubscription?.cancel();
            setState(() {
              _isPolling = false;
              _errorMessage = 'Votre course était déjà réglée : ce second débit '
                  'vous a été remboursé par Moovi.';
            });
          } else if (statusResult.isDuplicate) {
            _pollingSubscription?.cancel();
            setState(() {
              _isPolling = false;
              _errorMessage = 'Votre course était déjà réglée : ce second débit '
                  'vous sera remboursé par le support Moovi.';
            });
          } else if (statusResult.isCompleted) {
            _pollingSubscription?.cancel();
            // La course est marquée payée par l'API dès la confirmation PawaPay.
            if (!mounted) return;
            setState(() {
              _isPolling = false;
              _isSuccess = true;
            });
            await Future.delayed(const Duration(seconds: 2));
            if (mounted) Navigator.pop(context, true);
          } else if (statusResult.isFailed) {
            _pollingSubscription?.cancel();
            setState(() {
              _isPolling = false;
              _errorMessage = statusResult.message ?? 'Le paiement a été refusé ou annulé.';
            });
          }
        }, onError: (e) {
          if (!mounted) return;
          setState(() {
            _isPolling = false;
            _errorMessage = 'Erreur de communication : $e';
          });
        });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        18,
        20,
        MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            const SizedBox(height: 16),

            if (_loadingConfig) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator(color: _accent)),
              ),
            ] else if (_isSuccess) ...[
              _buildSuccessView(),
            ] else if (_isPolling) ...[
              _buildPollingView(),
            ] else ...[
              _buildFormView(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFormView() {
    final country = _country;
    final mobileMoney = country != null && !_cash;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Règlement de la course',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: _ink,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'Mobile Money',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: _accent,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          country == null
              ? 'Total à régler (${currencyLabel(_currency)})'
              : 'Total à régler : ${country.name} (${currencyLabel(_currency)})',
          style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
        ),
        const SizedBox(height: 14),

        // Carte récapitulative du montant
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _cream,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'MONTANT TOTAL',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: Colors.grey,
                      ),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _money(widget.amount),
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                          color: _accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.account_balance_wallet_rounded,
                size: 36,
                color: _accent,
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),

        if (country == null) ...[
          // Pays sans Mobile Money (Maroc) ou non proposé par l'API.
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Le paiement Mobile Money n\'est pas disponible dans ce pays : '
              'réglez votre chauffeur en espèces.',
              style: TextStyle(fontSize: 13, color: Colors.grey.shade800),
            ),
          ),
          const SizedBox(height: 18),
        ] else ...[
          const Text(
            'Moyen de paiement',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _ink,
            ),
          ),
          const SizedBox(height: 12),

          // Opérateurs Mobile Money du pays de la course
          for (final op in country.operators) ...[
            _buildMethodOption(
              title: op.shortName,
              subtitle: !_operatorPicked &&
                      PawaPayService.detectOperator(
                                  country, _phoneController.text)
                              ?.code ==
                          op.code
                  ? 'Suggéré d\'après votre numéro'
                  : 'Validation sur votre téléphone',
              icon: Icons.phone_android_rounded,
              color: _brandColor(op.brand),
              selected: !_cash && _operator?.code == op.code,
              onTap: () => setState(() {
                _cash = false;
                _operator = op;
                _operatorPicked = true;
                _errorMessage = null;
              }),
            ),
            const SizedBox(height: 8),
          ],
        ],
        if (widget.allowCash) ...[
          _buildMethodOption(
            title: 'Espèces (Cash)',
            subtitle: 'Payer directement au chauffeur',
            icon: Icons.payments_rounded,
            color: Colors.green.shade700,
            selected: _cash,
            onTap: () => setState(() {
              _cash = true;
              _errorMessage = null;
            }),
          ),
          const SizedBox(height: 8),
        ],

        const SizedBox(height: 10),

        // Champ numéro Mobile Money
        if (mobileMoney) ...[
          Text(
            'Numéro Mobile Money (${country.name})',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: _ink,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Row(
              children: [
                Text(
                  '${country.flag} ${country.dialCode}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                const SizedBox(width: 10),
                Container(width: 1, height: 24, color: Colors.grey.shade300),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _phoneController,
                    keyboardType: TextInputType.phone,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')),
                      LengthLimitingTextInputFormatter(16),
                    ],
                    onChanged: _onPhoneChanged,
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      hintText: 'Numéro Mobile Money',
                    ),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${country.operators.map((o) => o.shortName).join(', ')}. '
            'Paiement sécurisé par PawaPay.',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 18),
        ],

        // Message d'erreur éventuel
        if (_errorMessage != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.red.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.red.shade200),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline, color: Colors.red, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _errorMessage!,
                    style: const TextStyle(color: Colors.red, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Bouton de confirmation
        SizedBox(
          width: double.infinity,
          height: 54,
          child: ElevatedButton(
            onPressed: _isLoading
                ? null
                : (_cash || (mobileMoney && _operator != null))
                    ? _handlePayment
                    : () => Navigator.pop(context, false),
            style: ElevatedButton.styleFrom(
              backgroundColor: _accent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              elevation: 0,
            ),
            child: _isLoading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                  )
                : Text(
                    _cash
                        ? 'Valider le paiement en espèces'
                        : mobileMoney
                            ? 'Payer ${_money(widget.amount)}'
                            : 'Fermer',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  /// Couleur de la marque de l'opérateur (pastille de l'icône).
  static Color _brandColor(String brand) {
    switch (brand) {
      case 'airtel':
        return Colors.red.shade700;
      case 'moov':
        return Colors.blue.shade800;
      case 'orange':
        return Colors.orange.shade800;
      case 'free':
        return Colors.red.shade900;
      case 'wave':
        return Colors.lightBlue.shade600;
      case 'mixx':
        return Colors.amber.shade800;
      default:
        return _accent;
    }
  }

  Widget _buildMethodOption({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final isSelected = selected;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected ? _accent.withValues(alpha: 0.06) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? _accent : Colors.grey.shade300,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                      color: _ink,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                  ),
                ],
              ),
            ),
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: isSelected ? _inkSoft : Colors.transparent,
                shape: BoxShape.circle,
                border: isSelected
                    ? null
                    : Border.all(color: Colors.grey.shade400, width: 2),
              ),
              child: isSelected
                  ? const Icon(Icons.check_rounded, color: Colors.white, size: 15)
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPollingView() {
    return Column(
      children: [
        const SizedBox(height: 20),
        Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 80,
              height: 80,
              child: CircularProgressIndicator(
                strokeWidth: 4,
                valueColor: const AlwaysStoppedAnimation(_accent),
                backgroundColor: _accent.withValues(alpha: 0.15),
              ),
            ),
            const Icon(
              Icons.phone_iphone_rounded,
              size: 40,
              color: _accent,
            ),
          ],
        ),
        const SizedBox(height: 24),
        const Text(
          'Confirmation sur votre téléphone',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: _ink,
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            _statusMessage ?? 'Saisissez votre code secret Mobile Money pour confirmer le paiement.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: Colors.grey.shade700,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            'Montant : ${_money(widget.amount)} • ${_operator?.shortName ?? 'Mobile Money'}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 28),
        OutlinedButton(
          onPressed: () {
            _pollingSubscription?.cancel();
            setState(() {
              _isPolling = false;
            });
          },
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.grey.shade800,
            side: BorderSide(color: Colors.grey.shade400),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          child: const Text('Fermer (la demande reste valable sur le téléphone)'),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _buildSuccessView() {
    return Column(
      children: [
        const SizedBox(height: 20),
        Container(
          width: 80,
          height: 80,
          decoration: const BoxDecoration(
            color: Color(0xFFE8F5E9),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.check_circle_rounded,
            size: 54,
            color: Color(0xFF2E7D32),
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Paiement Confirmé !',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w900,
            color: _ink,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Votre course de ${_money(widget.amount)} a été réglée avec succès.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
        ),
        const SizedBox(height: 14),
        if (_transactionId != null)
          Text(
            'Référence : $_transactionId',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
          ),
        const SizedBox(height: 24),
      ],
    );
  }
}
