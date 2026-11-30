import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/api_client.dart' show errorMessage;
import '../../services/driver_service.dart';
import '../../services/pawapay_service.dart';
import '../../services/session.dart';
import '../../theme/moovi_countries.dart';
import '../../theme/moovi_tokens.dart';
import '../../widgets/account_pages.dart';
import '../test/driver_theme.dart';
import 'mobile_money_sheet.dart' show operatorNameFor;
import 'moovi_format.dart';
import 'wallet_widgets.dart';

/// Ouvre le parcours de recharge plein écran (maquettes 112 → 116 → 114 →
/// 113 / 115). Renvoie true si le wallet a été crédité.
Future<bool?> openRechargeWallet(BuildContext context, {WalletInfo? wallet}) {
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => RechargeWalletPage(wallet: wallet)),
  );
}

/// Recharge Mobile Money disponible dans le pays du chauffeur (faux au Maroc).
bool rechargeAvailable(WalletInfo? wallet) {
  if (wallet != null) return wallet.mobileMoneyEnabled;
  final country = countryForPhone(AppSession.instance.currentUser?.phoneNumber);
  return country?.mobileMoney ?? true;
}

/// Message affiché à la place du bouton de recharge (Maroc : pas de Mobile
/// Money, le wallet est crédité par l'administration Moovi).
String rechargeUnavailableText(WalletInfo? wallet) {
  final country = wallet?.country ??
      countryForPhone(AppSession.instance.currentUser?.phoneNumber);
  final name = country?.name;
  return name == null
      ? 'Dans votre pays, la recharge se fait auprès de Moovi : contactez l\'assistance'
      : 'Au $name, la recharge se fait auprès de Moovi : contactez l\'assistance';
}

enum _Step { amount, operator, pending, success, failure }

/// Recharge du wallet chauffeur par Mobile Money (PawaPay via l'API Moovi).
class RechargeWalletPage extends StatefulWidget {
  const RechargeWalletPage({super.key, this.wallet});

  /// Dernier état connu du wallet (solde, limites, pays) ; rechargé sinon.
  final WalletInfo? wallet;

  @override
  State<RechargeWalletPage> createState() => _RechargeWalletPageState();
}

class _RechargeWalletPageState extends State<RechargeWalletPage> {
  final _amountCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();

  _Step _step = _Step.amount;
  WalletInfo? _wallet;
  bool _loading = true;

  MooviCountry? _mooviCountry;
  PawaPayCountry? _country;
  PawaPayOperator? _operator;

  /// Opérateur choisi explicitement (carte touchée) : il n'est plus jamais
  /// remplacé par la détection d'après le numéro.
  bool _operatorPicked = false;
  int? _chip;

  int _min = 500;
  int _max = 500000;

  /// Après une recharge réussie : proposer d'enregistrer le numéro utilisé.
  bool _numberSaved = false;
  bool _savingNumber = false;

  String? _error;
  bool _submitting = false;

  String _depositId = '';
  num _oldBalance = 0;
  num? _newBalance;
  num? _credited;
  String? _failureReason;
  DateTime? _completedAt;
  StreamSubscription<PawaPayDepositResult>? _pollSub;

  String get _userPhone => AppSession.instance.currentUser?.phoneNumber ?? '';
  int get _amount => int.tryParse(_amountCtrl.text) ?? 0;
  String? get _currency => _wallet?.currencyCode ?? _mooviCountry?.currency;
  String _money(num v) => formatMoney(v, currency: _currency);

  @override
  void initState() {
    super.initState();
    _wallet = widget.wallet;
    _init();
  }

  @override
  void dispose() {
    _pollSub?.cancel();
    _amountCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final config = PawaPayService.instance.loadConfiguration();
    if (_wallet == null) {
      try {
        _wallet =
            WalletInfo(await DriverService.instance.getWallet(perPage: 1));
      } catch (_) {}
    }
    await config;
    if (!mounted) return;
    final wallet = _wallet;
    _mooviCountry =
        wallet?.country ?? countryForPhone(_userPhone) ?? kDefaultCountry;
    final enabled =
        wallet?.mobileMoneyEnabled ?? _mooviCountry?.mobileMoney ?? false;
    _country = enabled
        ? PawaPayService.countryFor(wallet?.countryCode ?? _mooviCountry!.iso3)
        : null;
    _min = wallet?.rechargeMin ?? 500;
    _max = wallet?.rechargeMax ?? 500000;

    final country = _country;
    if (country != null) {
      // Numéro Mobile Money enregistré, sinon numéro de l'utilisateur s'il
      // est du même pays ; numéro de test PawaPay uniquement en bac à sable.
      var phone = '';
      final saved = wallet?.mobileMoneyPhone;
      if (saved != null) {
        phone = PawaPayService.localDigits(saved, country);
        _operator = country.operators
            .where((o) => o.code == wallet?.mobileMoneyOperator)
            .firstOrNull;
      } else if (countryForPhone(_userPhone)?.iso3 == country.code) {
        phone = PawaPayService.localDigits(_userPhone, country);
      }
      if (PawaPayService.instance.environment == 'sandbox') {
        phone = PawaPayService.getSandboxTestNumber(country.code);
      }
      _phoneCtrl.text = phone;
    }
    setState(() => _loading = false);
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  void _addChip(int value) {
    final next = (_amount + value).clamp(0, 9999999);
    setState(() {
      _chip = value;
      _error = null;
      _amountCtrl.text = '$next';
      _amountCtrl.selection =
          TextSelection.collapsed(offset: _amountCtrl.text.length);
    });
  }

  void _useMyNumber() {
    final country = _country;
    if (country == null || _userPhone.isEmpty) return;
    setState(() =>
        _phoneCtrl.text = PawaPayService.localDigits(_userPhone, country));
  }

  void _toOperator() {
    FocusScope.of(context).unfocus();
    final amount = _amount;
    if (amount < _min || amount > _max) {
      setState(() => _error =
          'Le montant doit être compris entre ${_money(_min)} et ${_money(_max)}.');
      return;
    }
    if (PawaPayService.localDigits(_phoneCtrl.text, _country!).length < 6) {
      setState(() => _error = 'Saisissez le numéro Mobile Money à débiter.');
      return;
    }
    final ops = _country!.operators;
    final current = _operator;
    final currentValid =
        current != null && ops.any((o) => o.code == current.code);
    setState(() {
      _error = null;
      // Présélection (numéro enregistré, puis préfixe) seulement tant que
      // le chauffeur n'a pas choisi lui-même un opérateur.
      if (!_operatorPicked || !currentValid) {
        _operatorPicked = false;
        final detected =
            PawaPayService.detectOperator(_country!, _phoneCtrl.text);
        final savedOp = _isSavedNumber
            ? ops
                .where((o) => o.code == _wallet?.mobileMoneyOperator)
                .firstOrNull
            : null;
        _operator = savedOp ??
            detected ??
            (currentValid ? current : ops.firstOrNull);
      }
      _step = _Step.operator;
    });
  }

  Future<void> _startDeposit() async {
    final country = _country;
    final op = _operator;
    if (country == null || op == null || _submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    _oldBalance = _wallet?.balance ?? 0;
    final result = await PawaPayService.instance.initiateDeposit(
      amount: _amount,
      phoneNumber: _phoneCtrl.text.trim(),
      country: country,
      operator: op,
    );
    if (!mounted) return;
    setState(() => _submitting = false);

    if (!result.success) {
      if (result.errorCode == 'AMOUNT_OUT_OF_RANGE') {
        final d = result.errorDetails;
        setState(() {
          _min = (d?['min'] as num?)?.round() ?? _min;
          _max = (d?['max'] as num?)?.round() ?? _max;
          _step = _Step.amount;
          _error =
              'Le montant doit être compris entre ${_money(_min)} et ${_money(_max)}.';
        });
        return;
      }
      if (result.errorCode == null && result.depositId.isEmpty) {
        // Réseau / serveur injoignable : la demande n'est pas partie.
        setState(() => _error = result.errorMessage);
        return;
      }
      _fail(result.rejectionReason ?? result.errorMessage, result.depositId);
      return;
    }

    setState(() {
      _depositId = result.depositId;
      _step = _Step.pending;
    });
    _pollSub = PawaPayService.instance
        .pollDepositStatus(
            depositId: result.depositId, isSimulated: result.isSimulated)
        .listen((status) {
      if (!mounted) return;
      if (status.isCompleted) {
        _pollSub?.cancel();
        setState(() {
          _credited = status.amount ?? _amount;
          _newBalance =
              status.walletBalance ?? (_oldBalance + (_credited ?? 0));
          _completedAt = DateTime.now();
          _step = _Step.success;
        });
      } else if (status.isFailed) {
        _pollSub?.cancel();
        _fail(status.rejectionReason ?? status.errorMessage, status.depositId);
      }
    }, onError: (Object e) {
      if (mounted) _fail('Erreur de connexion : $e', _depositId);
    });
  }

  /// Le numéro saisi est celui enregistré pour le chauffeur.
  bool get _isSavedNumber {
    final saved = _wallet?.mobileMoneyPhone;
    final country = _country;
    if (saved == null || country == null) return false;
    return PawaPayService.localDigits(saved, country) ==
        PawaPayService.localDigits(_phoneCtrl.text, country);
  }

  Future<void> _saveNumber() async {
    final country = _country;
    final op = _operator;
    if (country == null || op == null || _savingNumber) return;
    setState(() => _savingNumber = true);
    try {
      await DriverService.instance.setMobileMoney(
        phoneNumber: PawaPayService.localDigits(_phoneCtrl.text, country),
        operatorCode: op.code,
      );
      if (mounted) setState(() => _numberSaved = true);
    } catch (e) {
      if (mounted) showDriverSnack(context, errorMessage(e), error: true);
    } finally {
      if (mounted) setState(() => _savingNumber = false);
    }
  }

  void _fail(String? reason, String depositId) {
    setState(() {
      _depositId = depositId;
      _failureReason = (reason == null || reason.isEmpty)
          ? 'Paiement refusé ou annulé.'
          : reason;
      _step = _Step.failure;
    });
  }

  void _retry() => setState(() {
        _step = _Step.amount;
        _error = null;
        _failureReason = null;
        _depositId = '';
      });

  Future<void> _back() async {
    switch (_step) {
      case _Step.amount:
        Navigator.of(context).pop(false);
      case _Step.operator:
        setState(() => _step = _Step.amount);
      case _Step.pending:
        await _confirmLeave();
      case _Step.success:
        Navigator.of(context).pop(true);
      case _Step.failure:
        Navigator.of(context).pop(false);
    }
  }

  Future<void> _confirmLeave() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quitter la page ?'),
        content: const Text(
            'Si vous validez le paiement sur votre téléphone, votre solde sera '
            'crédité automatiquement.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Rester')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Quitter')),
        ],
      ),
    );
    if (leave == true && mounted) {
      _pollSub?.cancel();
      Navigator.of(context).pop(false);
    }
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  String _phoneDisplay() {
    final country = _country;
    if (country == null) return _phoneCtrl.text;
    final digits = PawaPayService.localDigits(_phoneCtrl.text, country);
    final groups = <String>[];
    for (var i = 0; i < digits.length; i += 2) {
      groups.add(digits.substring(i, (i + 2).clamp(0, digits.length)));
    }
    return '${country.dialCode} ${groups.join(' ')}';
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_loading) {
      body = const Center(
          child: CircularProgressIndicator(color: MooviColors2.orange));
    } else if (_country == null) {
      body = _unavailable();
    } else {
      body = AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        child: KeyedSubtree(key: ValueKey(_step), child: _stepBody()),
      );
    }

    return PopScope(
      canPop: _step == _Step.amount || _country == null || _loading,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(children: [
            WalletTopBar(
              title: 'Mon Wallet',
              leading: RoundBackButton(onTap: _back),
            ),
            Expanded(child: body),
          ]),
        ),
      ),
    );
  }

  Widget _stepBody() {
    final (List<Widget> children, Widget? button) = switch (_step) {
      _Step.amount => (_amountStep(), _bottomButton('Continuer', _toOperator)),
      _Step.operator => (
          _operatorStep(),
          _bottomButton('Continuer', _operator == null ? null : _startDeposit,
              loading: _submitting)
        ),
      _Step.pending => (_pendingStep(), null),
      _Step.success => (
          _successStep(),
          _bottomButton(
              'Retour au Wallet', () => Navigator.of(context).pop(true),
              arrow: false)
        ),
      _Step.failure => (
          _failureStep(),
          _bottomButton('Réessayer', _retry, arrow: false)
        ),
    };
    return Column(children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: children,
        ),
      ),
      if (button != null) button,
    ]);
  }

  Widget _bottomButton(String label, VoidCallback? onTap,
      {bool loading = false, bool arrow = true}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
      child: Center(
        child: SizedBox(
          width: 280,
          child: OrangeButton(
            label: label,
            height: 52,
            trailingIcon: arrow ? Icons.arrow_forward_rounded : null,
            loading: loading,
            onPressed: onTap,
          ),
        ),
      ),
    );
  }

  Widget _secureRow() {
    return Row(children: [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 22, 10),
        decoration: BoxDecoration(
          color: MooviColors2.chipGrey,
          borderRadius: BorderRadius.circular(24),
        ),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.lock_rounded, size: 18, color: MooviColors2.ink),
          SizedBox(width: 12),
          MonoLabel('PAIEMENT\nSÉCURISÉ',
              size: 10.5, weight: FontWeight.w700, color: Color(0xFFB2600A)),
        ]),
      ),
      const Spacer(),
      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        const Text('Solde actuel :', style: MooviText.muted),
        Text.rich(
            TextSpan(children: [
              TextSpan(
                text: formatNumber(_wallet?.balance ?? 0),
                style: const TextStyle(
                    fontWeight: FontWeight.w700, color: MooviColors2.action),
              ),
              TextSpan(text: ' ${currencyLabel(_currency)}'),
            ]),
            style: MooviText.body.copyWith(fontSize: 15)),
      ]),
    ]);
  }

  Widget _sectionTitle(String text, {Widget? trailing}) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 10),
        child: Row(children: [
          Expanded(
            child: Text(text,
                style: MooviText.heading.copyWith(fontWeight: FontWeight.w500)),
          ),
          if (trailing != null) trailing,
        ]),
      );

  Widget _errorText() => _error == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: MooviColors2.dangerSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(children: [
              const Icon(Icons.error_outline_rounded,
                  color: MooviColors2.danger, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(_error!,
                    style: const TextStyle(
                        color: MooviColors2.danger, fontSize: 12.5)),
              ),
            ]),
          ),
        );

  // --- 112 : montant -----------------------------------------------------------

  List<Widget> _amountStep() {
    final country = _country!;
    final fee = _wallet?.rechargeFee ?? 0;
    const white = Colors.white;
    return [
      _secureRow(),
      _sectionTitle('Montant à recharger'),
      Container(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        decoration: BoxDecoration(
          color: MooviColors2.orange,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(children: [
          const MonoLabel('SAISIR UN MONTANT',
              size: 11, color: white, weight: FontWeight.w700),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(
              child: IntrinsicWidth(
                child: TextField(
                  controller: _amountCtrl,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(7),
                  ],
                  onChanged: (_) => setState(() {
                    _chip = null;
                    _error = null;
                  }),
                  style: const TextStyle(
                    fontFamily: MooviText.family,
                    fontSize: 40,
                    fontWeight: FontWeight.w700,
                    color: MooviColors2.ink,
                  ),
                  cursorColor: MooviColors2.ink,
                  decoration: const InputDecoration(
                    hintText: '0',
                    hintStyle: TextStyle(color: Color(0x80FFFFFF)),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Text(currencyLabel(_currency),
                style: const TextStyle(
                    fontFamily: MooviText.family,
                    fontSize: 26,
                    fontWeight: FontWeight.w300,
                    color: white)),
          ]),
          const SizedBox(height: 6),
          Container(
              width: 64,
              height: 3,
              decoration: BoxDecoration(
                  color: white, borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 12),
          Text.rich(
            TextSpan(children: [
              const TextSpan(text: 'Min. '),
              TextSpan(
                  text: _money(_min),
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, color: MooviColors2.ink)),
              const TextSpan(text: '  •  Max. '),
              TextSpan(
                  text: _money(_max),
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, color: MooviColors2.ink)),
            ]),
            textAlign: TextAlign.center,
            style: const TextStyle(
                fontFamily: MooviText.family, fontSize: 13, color: white),
          ),
          const SizedBox(height: 6),
          const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.tune_rounded, size: 14, color: white),
            SizedBox(width: 6),
            MonoLabel("Limites définies par l'administration",
                size: 10, color: white, weight: FontWeight.w700),
          ]),
        ]),
      ),
      const SizedBox(height: 14),
      Row(children: [
        for (final v in const [1000, 2000, 5000, 10000]) ...[
          Expanded(child: _amountChip(v)),
          if (v != 10000) const SizedBox(width: 8),
        ],
      ]),
      _sectionTitle(
        'Numéro Mobile Money',
        trailing: _userPhone.isEmpty
            ? null
            : TextButton.icon(
                onPressed: _useMyNumber,
                style: TextButton.styleFrom(
                  foregroundColor: MooviColors2.orange,
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.account_circle_outlined, size: 18),
                label: const Text('Mon numéro',
                    style: TextStyle(fontWeight: FontWeight.w600)),
              ),
      ),
      Transform.translate(
        offset: const Offset(0, -6),
        child: const Text('Le compte qui sera débité pour le rechargement',
            style: TextStyle(fontSize: 13, color: MooviColors2.action)),
      ),
      const SizedBox(height: 6),
      WhiteCard(
        padding: const EdgeInsets.fromLTRB(10, 6, 14, 6),
        radius: 16,
        child: Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: MooviColors2.chipGrey,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text('${country.flag} ${country.dialCode}',
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')),
                LengthLimitingTextInputFormatter(16),
              ],
              onChanged: (_) => setState(() => _error = null),
              style: const TextStyle(
                fontFamily: MooviText.family,
                fontSize: 20,
                fontWeight: FontWeight.w500,
                letterSpacing: 1,
                color: MooviColors2.ink,
              ),
              decoration: const InputDecoration(
                hintText: 'Numéro',
                border: InputBorder.none,
                hintStyle: TextStyle(color: Color(0xFFB8BCC2)),
              ),
            ),
          ),
          const Icon(Icons.phone_iphone_rounded,
              color: MooviColors2.action, size: 22),
        ]),
      ),
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: MooviColors2.chipGrey,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(children: [
          Row(children: [
            const MonoLabel('RÉCAPITULATIF', size: 11, color: MooviColors2.ink),
            const Spacer(),
            Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                    color: MooviColors2.success, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            const Text('Instantané', style: TextStyle(fontSize: 12)),
          ]),
          const SizedBox(height: 14),
          _summaryRow('Montant de recharge', _money(_amount)),
          const SizedBox(height: 10),
          _summaryRow('Compte débité', _phoneDisplay()),
          const SizedBox(height: 12),
          Row(children: [
            const Expanded(
              child: Text('Frais éventuels',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                  color: Colors.white, borderRadius: BorderRadius.circular(8)),
              child: Text('(${_money(fee)})',
                  style: const TextStyle(
                      fontSize: 12,
                      color: MooviColors2.success,
                      fontWeight: FontWeight.w600)),
            ),
          ]),
        ]),
      ),
      _errorText(),
    ];
  }

  Widget _summaryRow(String label, String value) => Row(children: [
        Expanded(
          child: Text(label,
              style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: MooviColors2.brown)),
        ),
        Text(value,
            style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: MooviColors2.ink)),
      ]);

  Widget _amountChip(int value) {
    final selected = _chip == value;
    return Material(
      color: selected ? MooviColors2.action : Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _addChip(value),
        child: Container(
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: selected ? MooviColors2.action : MooviColors2.border),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('+${formatNumber(value)}',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: selected ? Colors.white : MooviColors2.ink,
                )),
          ),
        ),
      ),
    );
  }

  // --- 116 : opérateur ---------------------------------------------------------

  List<Widget> _operatorStep() {
    final country = _country!;
    final detected = PawaPayService.detectOperator(country, _phoneCtrl.text);
    final fee = _wallet?.rechargeFee ?? 0;
    return [
      _secureRow(),
      const SizedBox(height: 14),
      Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          boxShadow: MooviShape.softShadow,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const MonoLabel('MONTANT À CRÉDITER',
                            size: 11, color: MooviColors2.brown),
                        const SizedBox(height: 4),
                        Text.rich(TextSpan(children: [
                          TextSpan(
                              text: formatNumber(_amount),
                              style: const TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w700,
                                  color: MooviColors2.action)),
                          TextSpan(
                              text: ' ${currencyLabel(_currency)}',
                              style: const TextStyle(
                                  fontSize: 22, color: MooviColors2.ink)),
                        ])),
                      ]),
                ),
                Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                      color: MooviColors2.chipGrey, shape: BoxShape.circle),
                  child: const Icon(Icons.account_balance_wallet_outlined,
                      color: MooviColors2.ink, size: 22),
                ),
              ]),
              const SizedBox(height: 14),
              Row(children: [
                const Expanded(
                  child: Text('Numéro Mobile Money à débiter',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: MooviColors2.brown)),
                ),
                const SizedBox(width: 8),
                MonoLabel(_phoneDisplay(),
                    size: 12.5,
                    color: MooviColors2.ink,
                    weight: FontWeight.w700),
              ]),
              const SizedBox(height: 8),
              Text('Frais éventuels : ${_money(fee)}',
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: MooviColors2.brown)),
            ]),
          ),
          Container(
            width: double.infinity,
            color: const Color(0xFFF7F8F9),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: const Row(children: [
              Icon(Icons.check_circle_outline_rounded,
                  size: 18, color: MooviColors2.action),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                    'Disponible immédiatement pour les prochaines courses',
                    style: TextStyle(fontSize: 13.5)),
              ),
            ]),
          ),
        ]),
      ),
      _sectionTitle(
        'Moyens disponibles',
        trailing: const MonoLabel('Opérateur détecté\nselon le numéro',
            size: 10,
            color: MooviColors2.action,
            weight: FontWeight.w700,
            textAlign: TextAlign.end),
      ),
      if (country.operators.isEmpty)
        const WalletEmptyCard(
          title: 'Aucun opérateur disponible',
          text: 'Contactez l\'assistance Moovi pour recharger votre wallet.',
          icon: Icons.phone_disabled_rounded,
        ),
      for (final op in country.operators) ...[
        _operatorCard(op, recommended: op.code == detected?.code),
        const SizedBox(height: 10),
      ],
      _errorText(),
    ];
  }

  Widget _operatorCard(PawaPayOperator op, {required bool recommended}) {
    final selected = _operator?.code == op.code;
    return GestureDetector(
      onTap: () => setState(() {
        _operator = op;
        _operatorPicked = true;
      }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFFFF8F2) : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? MooviColors2.orange : const Color(0xFFF0F1F3),
            width: selected ? 1.5 : 1,
          ),
          boxShadow: MooviShape.softShadow,
        ),
        child: Row(children: [
          Container(
            width: 50,
            height: 50,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? const Color(0xFF1E1E1E) : MooviColors2.chipGrey,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(op.initials,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : MooviColors2.ink,
                )),
          ),
          const SizedBox(width: 14),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(op.shortName,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w600)),
                  if (recommended)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: MooviColors2.peach,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: const MonoLabel('RECOMMANDÉ',
                          size: 8.5,
                          weight: FontWeight.w700,
                          color: Color(0xFFB2600A)),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                recommended
                    ? 'Validation sécurisée sur votre téléphone'
                    : 'Paiement direct sécurisé',
                style:
                    const TextStyle(fontSize: 12.5, color: MooviColors2.brown),
              ),
            ]),
          ),
          const SizedBox(width: 8),
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: selected ? MooviColors2.orange : MooviColors2.border,
              shape: BoxShape.circle,
            ),
            child: selected
                ? const Icon(Icons.check_rounded, color: Colors.white, size: 16)
                : null,
          ),
        ]),
      ),
    );
  }

  // --- 114 : en attente --------------------------------------------------------

  Widget _detailRow(String label, Widget value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(children: [
          Text(label,
              style: const TextStyle(fontSize: 14, color: MooviColors2.brown)),
          const SizedBox(width: 12),
          Expanded(
              child: Align(alignment: Alignment.centerRight, child: value)),
        ]),
      );

  Widget _operatorPill() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: MooviColors2.chipGrey,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
                color: MooviColors2.orange, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(_operator?.shortName ?? 'Mobile Money',
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
          ),
        ]),
      );

  Widget _amountText(num amount, {double size = 18}) =>
      Text.rich(TextSpan(children: [
        TextSpan(
            text: formatNumber(amount),
            style: TextStyle(fontSize: size, fontWeight: FontWeight.w700)),
        TextSpan(
            text: ' ${currencyLabel(_currency)}',
            style: TextStyle(fontSize: size - 2)),
      ]));

  Widget _reference() => _depositId.isEmpty
      ? const Text('—')
      : Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: MooviColors2.chipGrey,
            borderRadius: BorderRadius.circular(6),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: MonoLabel(_depositId.toUpperCase(),
                size: 10.5, weight: FontWeight.w700, color: MooviColors2.ink),
          ),
        );

  List<Widget> _pendingStep() {
    return [
      const SizedBox(height: 10),
      Center(
        child: SizedBox(
          width: 80,
          height: 80,
          child: Stack(alignment: Alignment.center, children: [
            const SizedBox(
              width: 80,
              height: 80,
              child: CircularProgressIndicator(
                strokeWidth: 5,
                color: MooviColors2.orange,
                backgroundColor: MooviColors2.chipGrey,
              ),
            ),
            Icon(Icons.phone_android_rounded,
                size: 34, color: Colors.brown.shade700),
          ]),
        ),
      ),
      const SizedBox(height: 16),
      Text('En attente de confirmation...',
          textAlign: TextAlign.center,
          style: MooviText.heading
              .copyWith(fontWeight: FontWeight.w500, fontSize: 21)),
      const SizedBox(height: 14),
      WhiteCard(
        child: Column(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 34,
              height: 34,
              decoration: const BoxDecoration(
                  color: MooviColors2.peach, shape: BoxShape.circle),
              child: const Icon(Icons.notifications_active_outlined,
                  size: 18, color: MooviColors2.action),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Une demande de paiement a été envoyée sur votre téléphone. '
                'Veuillez la confirmer depuis votre compte Mobile Money.',
                style: TextStyle(
                    fontSize: 15.5, fontWeight: FontWeight.w500, height: 1.35),
              ),
            ),
          ]),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: MooviColors2.chipGrey,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text.rich(
              TextSpan(children: [
                const TextSpan(
                    text:
                        'Consultez les notifications ou composez le code secret sur '
                        'votre téléphone pour valider le débit de '),
                TextSpan(
                    text: _money(_amount),
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
              style: const TextStyle(
                  fontSize: 12.5, height: 1.4, color: MooviColors2.brown),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 14),
      WhiteCard(
        child: Column(children: [
          Row(children: [
            const Expanded(
              child: MonoLabel('DÉTAILS DE LA TRANSACTION',
                  size: 11, color: MooviColors2.ink),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: MooviColors2.peach,
                borderRadius: BorderRadius.circular(5),
              ),
              child: MonoLabel(currencyLabel(_currency),
                  size: 10,
                  weight: FontWeight.w700,
                  color: const Color(0xFFB2600A)),
            ),
          ]),
          const SizedBox(height: 8),
          _detailRow('Montant à créditer', _amountText(_amount, size: 20)),
          _detailRow('Opérateur', _operatorPill()),
          _detailRow(
              'Numéro débiteur',
              MonoLabel(_phoneDisplay(),
                  size: 12, weight: FontWeight.w700, color: MooviColors2.ink)),
          _detailRow('Référence', _reference()),
        ]),
      ),
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: MooviColors2.chipGrey,
          borderRadius: BorderRadius.circular(16),
        ),
        child:
            const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.info_outline_rounded, size: 18, color: Color(0xFFB2600A)),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Ne fermez pas cette page. La validation de votre solde sera '
              'automatiquement actualisée dès réception de la confirmation opérateur.',
              style: TextStyle(
                  fontSize: 12.5, height: 1.4, color: MooviColors2.brown),
            ),
          ),
        ]),
      ),
    ];
  }

  // --- 113 : succès ------------------------------------------------------------

  List<Widget> _successStep() {
    final at = _completedAt ?? DateTime.now();
    Widget balanceCard(String label, num value, {required bool highlight}) =>
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color:
                  highlight ? const Color(0xFFFFEDE4) : MooviColors2.chipGrey,
              borderRadius: BorderRadius.circular(12),
            ),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label,
                  style: const TextStyle(
                      fontSize: 13, color: MooviColors2.action)),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: _amountText(value),
              ),
            ]),
          ),
        );

    return [
      const SizedBox(height: 6),
      Center(
        child: Container(
          width: 70,
          height: 70,
          decoration: const BoxDecoration(
              color: Color(0xFFFFDCCB), shape: BoxShape.circle),
          alignment: Alignment.center,
          child: Container(
            width: 34,
            height: 34,
            decoration: const BoxDecoration(
                color: MooviColors2.action, shape: BoxShape.circle),
            child:
                const Icon(Icons.check_rounded, color: Colors.white, size: 22),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Text('Paiement réussi',
          textAlign: TextAlign.center,
          style: MooviText.heading
              .copyWith(fontSize: 24, fontWeight: FontWeight.w500)),
      const SizedBox(height: 4),
      const Text('Votre compte chauffeur a été crédité avec succès.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, color: MooviColors2.brown)),
      const SizedBox(height: 16),
      Row(children: [
        const Expanded(
            child: MonoLabel('RÉCAPITULATIF SOLDE',
                size: 11, color: MooviColors2.ink)),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: const Color(0xFFFFDCCB),
            borderRadius: BorderRadius.circular(8),
          ),
          child: const MonoLabel('Crédité',
              size: 10.5, weight: FontWeight.w700, color: MooviColors2.action),
        ),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        balanceCard('Ancien solde', _oldBalance, highlight: false),
        const SizedBox(width: 12),
        balanceCard('Nouveau solde', _newBalance ?? _oldBalance,
            highlight: true),
      ]),
      const SizedBox(height: 16),
      WhiteCard(
        child: Column(children: [
          _detailRow('Opérateur', _operatorPill()),
          _detailRow(
              'Numéro débité',
              Text(_phoneDisplay(),
                  style: const TextStyle(
                      fontSize: 14.5, fontWeight: FontWeight.w500))),
          _detailRow(
              'Date & Heure',
              Text(formatRelativeDate(at, upper: false),
                  style: const TextStyle(fontSize: 14.5))),
          _detailRow('Référence transaction', _reference()),
          _detailRow(
              'Montant débité', _amountText(_credited ?? _amount, size: 15)),
          _detailRow('Statut de la transaction',
              const Text('Succès', style: TextStyle(fontSize: 14.5))),
        ]),
      ),
      if (!_isSavedNumber || _numberSaved) ...[
        const SizedBox(height: 14),
        _saveNumberCard(),
      ],
    ];
  }

  /// Propose d'enregistrer le numéro pour les prochaines recharges.
  Widget _saveNumberCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _numberSaved ? const Color(0xFFE3F6EC) : MooviColors2.peach,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(children: [
        Icon(
            _numberSaved
                ? Icons.check_circle_rounded
                : Icons.bookmark_add_outlined,
            color: _numberSaved ? MooviColors2.success : MooviColors2.orange),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            _numberSaved
                ? 'Numéro enregistré : il sera proposé pour vos prochaines recharges.'
                : 'Enregistrer ${_phoneDisplay()} '
                    '(${operatorNameFor(_operator?.code)}) pour vos prochaines recharges ?',
            style: const TextStyle(fontSize: 13, height: 1.35),
          ),
        ),
        if (!_numberSaved)
          TextButton(
            onPressed: _savingNumber ? null : _saveNumber,
            style: TextButton.styleFrom(foregroundColor: MooviColors2.orange),
            child: _savingNumber
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: MooviColors2.orange),
                  )
                : const Text('Enregistrer',
                    style: TextStyle(fontWeight: FontWeight.w700)),
          ),
      ]),
    );
  }

  // --- 115 : échec -------------------------------------------------------------

  List<Widget> _failureStep() {
    final opName = _operator?.shortName ?? 'Mobile Money';
    return [
      const SizedBox(height: 6),
      Center(
        child: Container(
          width: 70,
          height: 70,
          decoration: const BoxDecoration(
              color: MooviColors2.dangerSoft, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: Container(
            width: 36,
            height: 36,
            decoration: const BoxDecoration(
                color: Color(0xFFC62828), shape: BoxShape.circle),
            child: const Icon(Icons.priority_high_rounded,
                color: Colors.white, size: 22),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Text('Paiement Échoué',
          textAlign: TextAlign.center,
          style: MooviText.heading
              .copyWith(fontSize: 24, fontWeight: FontWeight.w500)),
      const SizedBox(height: 4),
      const Text("Nous n'avons pas pu effectuer\nvotre recharge.",
          textAlign: TextAlign.center,
          style:
              TextStyle(fontSize: 15, height: 1.4, color: MooviColors2.brown)),
      const SizedBox(height: 18),
      WhiteCard(
        child: Column(children: [
          Row(children: [
            const Expanded(
              child: MonoLabel('DÉTAILS DE LA TENTATIVE',
                  size: 11, color: MooviColors2.ink),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: MooviColors2.dangerSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.circle, size: 7, color: Color(0xFFC62828)),
                SizedBox(width: 5),
                Text('Non abouti',
                    style: TextStyle(fontSize: 11.5, color: Color(0xFFC62828))),
              ]),
            ),
          ]),
          const SizedBox(height: 8),
          _detailRow('Montant', _amountText(_amount, size: 17)),
          _detailRow('Opérateur', _operatorPill()),
          _detailRow(
              'Numéro',
              MonoLabel(_phoneDisplay(),
                  size: 12, weight: FontWeight.w700, color: MooviColors2.ink)),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F8F9),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.info_outline_rounded,
                  size: 16, color: MooviColors2.ink),
              const SizedBox(width: 6),
              const Text('Motif constaté',
                  style:
                      TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(_failureReason ?? 'Paiement refusé ou annulé.',
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 12.5, height: 1.35)),
              ),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF4EC),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFFFE4D2)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(
                color: Color(0xFFFFDCCB), shape: BoxShape.circle),
            child: const Icon(Icons.lightbulb_outline_rounded,
                size: 17, color: MooviColors2.action),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Conseil de recharge',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                'Vérifiez votre solde sur l\'application $opName puis validez la '
                'notification de paiement dans les 60 secondes.',
                style: const TextStyle(
                    fontSize: 12.5, height: 1.4, color: Color(0xFFB2600A)),
              ),
            ]),
          ),
        ]),
      ),
    ];
  }

  // --- Pays sans Mobile Money (ex. Maroc) ---------------------------------------

  Widget _unavailable() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      children: [
        WalletEmptyCard(
          icon: Icons.support_agent_rounded,
          title: 'Recharge auprès de Moovi',
          text: rechargeUnavailableText(_wallet),
        ),
        const SizedBox(height: 18),
        OrangeButton(
          label: 'Contacter l\'assistance',
          icon: Icons.support_agent_rounded,
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const SupportPage())),
        ),
      ],
    );
  }
}
