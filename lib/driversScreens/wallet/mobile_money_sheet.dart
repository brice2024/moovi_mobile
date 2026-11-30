// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/api_client.dart';
import '../../services/driver_service.dart';
import '../../services/pawapay_service.dart';
import '../../services/session.dart';
import '../../theme/moovi_countries.dart';
import '../../theme/moovi_tokens.dart';
import '../test/driver_theme.dart';

/// Nom court d'un opérateur à partir de son code PawaPay (« Orange Money »).
String operatorNameFor(String? code) {
  if (code == null || code.isEmpty) return 'Mobile Money';
  for (final c in PawaPayService.instance.countries) {
    for (final op in c.operators) {
      if (op.code == code) return op.shortName;
    }
  }
  for (final c in kPawaPayCountries) {
    for (final op in c.operators) {
      if (op.code == code) return op.shortName;
    }
  }
  return code;
}

/// « +228 90 12 34 56 » à partir d'un numéro enregistré (local ou
/// international) et du pays.
String formatMobileMoneyPhone(String phone, PawaPayCountry? country) {
  if (country == null) return phone;
  final digits = PawaPayService.localDigits(phone, country);
  final groups = <String>[];
  for (var i = 0; i < digits.length; i += 2) {
    groups.add(digits.substring(i, (i + 2).clamp(0, digits.length)));
  }
  return '${country.dialCode} ${groups.join(' ')}';
}

/// Ouvre l'édition du numéro Mobile Money du chauffeur
/// (`PUT /api/drivers/me/mobile-money`). Renvoie {phoneNumber, operatorCode}
/// enregistré, ou null si annulé.
Future<Map<String, dynamic>?> showMobileMoneyEditor(
  BuildContext context, {
  String? countryCode,
  String? phoneNumber,
  String? operatorCode,
}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _MobileMoneySheet(
      countryCode: countryCode,
      phoneNumber: phoneNumber,
      operatorCode: operatorCode,
    ),
  );
}

class _MobileMoneySheet extends StatefulWidget {
  const _MobileMoneySheet(
      {this.countryCode, this.phoneNumber, this.operatorCode});

  final String? countryCode;
  final String? phoneNumber;
  final String? operatorCode;

  @override
  State<_MobileMoneySheet> createState() => _MobileMoneySheetState();
}

class _MobileMoneySheetState extends State<_MobileMoneySheet> {
  final _phone = TextEditingController();
  PawaPayCountry? _country;
  PawaPayOperator? _operator;

  /// Opérateur choisi explicitement (ou enregistré) : la saisie du numéro
  /// ne le remplace jamais ; la détection ne fait que présélectionner.
  bool _manualOperator = false;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await PawaPayService.instance.loadConfiguration();
    if (!mounted) return;
    final userPhone = AppSession.instance.currentUser?.phoneNumber;
    final code = widget.countryCode ?? countryForPhone(userPhone)?.iso3;
    final country = PawaPayService.countryFor(code);
    _country = country;
    if (country != null) {
      final start = widget.phoneNumber ??
          (countryForPhone(userPhone)?.iso3 == country.code ? userPhone : null);
      if (start != null) {
        _phone.text = PawaPayService.localDigits(start, country);
      }
      final saved = country.operators
          .where((o) => o.code == widget.operatorCode)
          .firstOrNull;
      _operator = saved ??
          PawaPayService.detectOperator(country, _phone.text) ??
          country.operators.firstOrNull;
      _manualOperator = saved != null;
    }
    setState(() => _loading = false);
  }

  void _onPhoneChanged(String value) {
    final country = _country;
    setState(() {
      _error = null;
      // Présélection seulement : un opérateur choisi n'est jamais remplacé.
      if (country != null && !_manualOperator) {
        _operator = PawaPayService.detectOperator(country, value) ?? _operator;
      }
    });
  }

  Future<void> _save() async {
    final country = _country;
    final op = _operator;
    if (country == null || op == null) return;
    final local = PawaPayService.localDigits(_phone.text, country);
    if (local.length < 6) {
      setState(() => _error = 'Saisissez un numéro Mobile Money valide.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await DriverService.instance
          .setMobileMoney(phoneNumber: local, operatorCode: op.code);
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = errorMessage(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.of(context).viewInsets.bottom;
    final country = _country;
    return Padding(
      padding: EdgeInsets.only(bottom: insets),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              20, 12, 20, 20 + MediaQuery.of(context).padding.bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 5,
                  decoration: BoxDecoration(
                    color: MooviColors2.border,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text('Numéro Mobile Money', style: MooviText.heading),
              const SizedBox(height: 4),
              const Text(
                'Numéro proposé pour recharger votre wallet. Vous pourrez '
                'toujours en saisir un autre au moment de la recharge.',
                style: MooviText.muted,
              ),
              const SizedBox(height: 18),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(
                      child: CircularProgressIndicator(
                          color: MooviColors2.orange)),
                )
              else if (country == null)
                const Text(
                  "Le Mobile Money n'est pas disponible dans votre pays : "
                  'la recharge se fait auprès de Moovi.',
                  style: MooviText.body,
                )
              else ...[
                WhiteCard(
                  padding: const EdgeInsets.fromLTRB(10, 4, 14, 4),
                  radius: 16,
                  child: Row(children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: MooviColors2.chipGrey,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text('${country.flag} ${country.dialCode}',
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _phone,
                        autofocus: _phone.text.isEmpty,
                        keyboardType: TextInputType.phone,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')),
                          LengthLimitingTextInputFormatter(16),
                        ],
                        onChanged: _onPhoneChanged,
                        style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 1),
                        decoration: const InputDecoration(
                          hintText: 'Numéro',
                          border: InputBorder.none,
                          hintStyle: TextStyle(color: Color(0xFFB8BCC2)),
                        ),
                      ),
                    ),
                  ]),
                ),
                const SizedBox(height: 16),
                const MonoLabel('OPÉRATEUR',
                    size: 11,
                    weight: FontWeight.w700,
                    color: MooviColors2.brown),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final op in country.operators)
                      ChoiceChip(
                        label: Text(op.shortName),
                        selected: _operator?.code == op.code,
                        onSelected: (_) => setState(() {
                          _operator = op;
                          _manualOperator = true;
                        }),
                        selectedColor: MooviColors2.orange,
                        backgroundColor: MooviColors2.chipGrey,
                        side: BorderSide.none,
                        showCheckmark: false,
                        labelStyle: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: _operator?.code == op.code
                              ? Colors.white
                              : MooviColors2.ink,
                        ),
                      ),
                  ],
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!,
                      style: const TextStyle(
                          color: MooviColors2.danger, fontSize: 13)),
                ],
                const SizedBox(height: 20),
                OrangeButton(
                  label: 'Enregistrer',
                  icon: Icons.check_rounded,
                  loading: _saving,
                  onPressed: _operator == null ? null : _save,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Ligne « Numéro Mobile Money » (maquette 111, Paramètres) : numéro et
/// opérateur enregistrés, bouton Ajouter / Modifier.
class MobileMoneyRow extends StatelessWidget {
  const MobileMoneyRow({
    super.key,
    required this.phoneNumber,
    required this.operatorCode,
    required this.countryCode,
    required this.onSaved,
  });

  final String? phoneNumber;
  final String? operatorCode;
  final String? countryCode;

  /// Appelé après l'enregistrement (rechargement des données).
  final VoidCallback onSaved;

  Future<void> _edit(BuildContext context) async {
    final saved = await showMobileMoneyEditor(
      context,
      countryCode: countryCode,
      phoneNumber: phoneNumber,
      operatorCode: operatorCode,
    );
    if (saved != null) {
      onSaved();
      if (context.mounted) {
        showDriverSnack(context, 'Numéro Mobile Money enregistré.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final phone = phoneNumber;
    final country = PawaPayService.countryFor(countryCode);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: MooviColors2.chipGrey,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        const Icon(Icons.phone_android_rounded,
            size: 20, color: MooviColors2.orange),
        const SizedBox(width: 10),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Numéro Mobile Money', style: TextStyle(fontSize: 15)),
            const SizedBox(height: 2),
            Text(
              phone == null
                  ? 'Aucun numéro enregistré'
                  : '${formatMobileMoneyPhone(phone, country)} • ${operatorNameFor(operatorCode)}',
              style: TextStyle(
                fontSize: 12.5,
                color: phone == null ? MooviColors2.textGrey : MooviColors2.ink,
                fontWeight: phone == null ? FontWeight.w400 : FontWeight.w600,
              ),
            ),
          ]),
        ),
        TextButton(
          onPressed: () => _edit(context),
          style: TextButton.styleFrom(foregroundColor: MooviColors2.orange),
          child: Text(phone == null ? 'Ajouter' : 'Modifier',
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }
}
