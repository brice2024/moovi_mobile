import 'dart:async';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../services/session.dart';
import '../services/ride_payment_service.dart';

/// Couleurs du parcours course (maquettes 11 à 16).
const _accent = Color(0xFFFF8A00);
const _ink = Color(0xFF452800);
const _inkSoft = Color(0xFF8C4A00);
const _cream = Color(0xFFFFE9D6);

enum PaymentMethodType {
  airtelMoney,
  moovMoney,
  cash,
}

/// Feuille de règlement d'une course : Airtel Money / Moov Money (PawaPay),
/// et espèces si [allowCash]. Renvoie true quand le paiement est confirmé.
Future<bool?> showMobileMoneyPaymentSheet({
  required BuildContext context,
  required String rideId,
  required int amount,
  required String departureAddress,
  required String destinationAddress,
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
  final String? defaultPhone;

  /// Propose aussi le règlement en espèces.
  final bool allowCash;

  const MobileMoneyPaymentSheet({
    super.key,
    required this.rideId,
    required this.amount,
    required this.departureAddress,
    required this.destinationAddress,
    this.defaultPhone,
    this.allowCash = true,
  });

  @override
  State<MobileMoneyPaymentSheet> createState() => _MobileMoneyPaymentSheetState();
}

class _MobileMoneyPaymentSheetState extends State<MobileMoneyPaymentSheet> {
  PaymentMethodType _selectedMethod = PaymentMethodType.airtelMoney;
  late final TextEditingController _phoneController;

  // États du flux de paiement
  bool _isLoading = false;
  bool _isPolling = false;
  String? _transactionId;
  String? _statusMessage;
  String? _errorMessage;
  bool _isSuccess = false;

  StreamSubscription<RidePaymentStatus>? _pollingSubscription;

  @override
  void initState() {
    super.initState();
    // Numéro par défaut ou utilisateur connecté
    final userPhone = widget.defaultPhone ?? AppSession.instance.currentUser?.phoneNumber ?? '';
    final initial = userPhone.startsWith('+241')
        ? '0${userPhone.substring(4).replaceAll(' ', '').replaceFirst(RegExp(r'^0'), '')}'
        : userPhone.replaceAll(' ', '');
    _phoneController = TextEditingController(text: initial);
    // Opérateur proposé d'après le numéro : 06… Moov, sinon Airtel.
    if (initial.replaceFirst(RegExp(r'^0'), '').startsWith('6')) {
      _selectedMethod = PaymentMethodType.moovMoney;
    }
  }

  @override
  void dispose() {
    _pollingSubscription?.cancel();
    _phoneController.dispose();
    super.dispose();
  }

  /// Code opérateur PawaPay.
  String get _operatorCode {
    switch (_selectedMethod) {
      case PaymentMethodType.airtelMoney:
        return 'AIRTEL_GAB';
      case PaymentMethodType.moovMoney:
        return 'MOOV_GAB';
      case PaymentMethodType.cash:
        return 'CASH';
    }
  }

  String get _providerLabel {
    switch (_selectedMethod) {
      case PaymentMethodType.airtelMoney:
        return 'Airtel Money Gabon';
      case PaymentMethodType.moovMoney:
        return 'Moov Money Gabon';
      case PaymentMethodType.cash:
        return 'Paiement en Espèces';
    }
  }

  Future<void> _handlePayment() async {
    setState(() {
      _errorMessage = null;
    });

    // Cas Espèces : c'est le chauffeur qui confirme l'encaissement dans son
    // application (l'API prélève alors la commission sur son portefeuille).
    if (_selectedMethod == PaymentMethodType.cash) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Remettez ${widget.amount} FCFA en espèces au chauffeur. Il confirmera l\'encaissement.'),
        ),
      );
      Navigator.pop(context, false);
      return;
    }

    // Mobile Money (Airtel / Moov) via PawaPay
    final phone = _phoneController.text.trim();
    if (phone.isEmpty) {
      setState(() => _errorMessage = 'Veuillez saisir votre numéro Mobile Money');
      return;
    }

    setState(() {
      _isLoading = true;
      _statusMessage = 'Envoi de la demande de paiement...';
    });

    final result = await RidePaymentService.instance.initiatePayment(
      rideId: widget.rideId,
      phoneNumber: phone.startsWith('+') ? phone : '+241$phone',
      operatorCode: _operatorCode,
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
          'Une demande de débit de ${widget.amount} FCFA a été envoyée sur votre téléphone.\nConfirmez en saisissant votre code PIN.';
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

          if (statusResult.isDuplicate) {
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

            // Écran de succès
            if (_isSuccess) ...[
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
          'Total à régler au Gabon (FCFA)',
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
              Column(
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
                  Text(
                    '${widget.amount} FCFA',
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      color: _accent,
                    ),
                  ),
                ],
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
        const Text(
          'Moyen de paiement',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
        ),
        const SizedBox(height: 12),

        // Options de paiement
        _buildMethodOption(
          type: PaymentMethodType.airtelMoney,
          title: 'Airtel Money Gabon',
          subtitle: 'Débit instantané (07x)',
          icon: Icons.phone_android_rounded,
          color: Colors.red.shade700,
        ),
        const SizedBox(height: 8),
        _buildMethodOption(
          type: PaymentMethodType.moovMoney,
          title: 'Moov Money Gabon',
          subtitle: 'Débit instantané (06x)',
          icon: Icons.phone_android_rounded,
          color: Colors.blue.shade800,
        ),
        if (widget.allowCash) ...[
          const SizedBox(height: 8),
          _buildMethodOption(
            type: PaymentMethodType.cash,
            title: 'Espèces (Cash)',
            subtitle: 'Payer directement au chauffeur',
            icon: Icons.payments_rounded,
            color: Colors.green.shade700,
          ),
        ],

        const SizedBox(height: 18),

        // Champ numéro Mobile Money
        if (_selectedMethod != PaymentMethodType.cash) ...[
          const Text(
            'Numéro Mobile Money (Gabon)',
            style: TextStyle(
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
                const Text(
                  '+241',
                  style: TextStyle(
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
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      hintText: 'Ex: 07 12 34 56',
                    ),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Airtel Money (07…) et Moov Money (06…). Paiement sécurisé par PawaPay.',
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
            onPressed: _isLoading ? null : _handlePayment,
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
                    _selectedMethod == PaymentMethodType.cash
                        ? 'Valider le paiement en espèces'
                        : 'Payer ${widget.amount} FCFA',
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

  Widget _buildMethodOption({
    required PaymentMethodType type,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
  }) {
    final isSelected = _selectedMethod == type;
    return GestureDetector(
      onTap: () => setState(() => _selectedMethod = type),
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
            'Montant : ${widget.amount} FCFA • $_providerLabel',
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
          'Votre course de ${widget.amount} FCFA a été réglée avec succès.',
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

